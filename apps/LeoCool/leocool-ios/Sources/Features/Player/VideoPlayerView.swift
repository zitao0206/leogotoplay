import SwiftUI
import UIKit
import LeogotoCoolKit

/// 播放器页：全屏播放 + 进度拖动 + 播放控制（上一个 / ±10s / 下一个）+ 循环模式 + 倍速滑块。
struct VideoPlayerView: View {
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss

    @StateObject private var viewModel: PlayerViewModel
    /// V6.33：画中画控制器
    @StateObject private var pip = PiPController()
    @State private var toastMessage: String?
    @State private var showRateSheet = false
    /// V6.31：「更多 → 其他」配置面板（V6.33 菜单项改名，sheet 标题不变）
    @State private var showPlaybackConfigSheet = false
    /// V6.31：后台播放 / 画中画开关，与 Me 设置共用同一组 key，改一处两处同步
    @AppStorage(PlaybackPrefs.backgroundPlayKey) private var backgroundPlay = true
    @AppStorage(PlaybackPrefs.pictureInPictureKey) private var pictureInPicture = false

    // V1.1.0：左右侧亮度 / 音量手势
    @StateObject private var volume = SystemVolumeController()
    @State private var brightness: Double = Double(UIScreen.main.brightness)
    @State private var activeSide: Side?
    @State private var scrubStartFraction: Double?
    @State private var dragStartValue: Double?
    /// V6.49：长按快进的计时任务。按住不动 0.35s 起速，一移动立刻取消。
    @State private var longPressTask: Task<Void, Never>?
    /// V6.49：一次触摸只起一次计时。取消后不能在同一次触摸里被后续事件重新arm，
    /// 否则横向划屏时小手抖动会让计时反复重启，滑到一半突然加速。
    @State private var didArmLongPressForTouch = false
    /// V6.23：MPVolumeView 只在「进场读系统音量」和「滑动调音量」期间挂在层级里。
    /// iOS 规则：只要它在 window 层级中就会抑制系统音量 HUD；平时移除，
    /// 用户按物理音量键时屏幕才会弹出系统音量条。
    @State private var volumeViewMounted = true

    // V6.21：右上角旋转键 —— 累计顺时针 90° 的次数，单调递增、不回绕。
    // 角度 = turns * 90，所以第 4 次点击是 270°→360° 继续顺时针，
    // 不会像 turns % 4 那样从 270° 倒着转回 0°。
    @State private var rotationTurns = 0
    /// 90° / 270° 时整页宽高互换（横屏展示）；0° / 180° / 360° 时保持竖屏比例。
    /// 由旋转次数派生，现有全部 isLandscape 布局分支原样复用。
    private var isLandscape: Bool { rotationTurns % 2 == 1 }
    private var rotationAngle: Double { Double(rotationTurns) * 90 }

    // V2.2：控制层显示状态（默认显示，3 秒无操作自动隐藏）
    @State private var showCastSheet = false
    /// V6.19：「更多」改成自绘弹层 —— 系统 Menu 宽度不可控，且展开时没有
    /// isPresented 可以冻结自动隐藏，3 秒后 topBar 被摘掉会导致菜单项点击丢失。
    @State private var showMoreMenu = false
    /// V6.20：循环模式菜单同款改造。原来是系统 Menu，展开期间 3 秒自动隐藏
    /// 照跑，bottomPanel 被 allowsHitTesting(false) 摘掉后四个选项点不动。
    @State private var showLoopMenu = false
    @State private var controlsVisible = true
    @State private var autoHideTask: Task<Void, Never>?

    // V2.4：锁定播放（只留解锁按钮可点）
    @State private var isLocked = false
    /// V2.5：锁模式下锁按钮 / 进度条也走 3 秒自动隐藏，点画面再次唤回。
    @State private var lockUIvisible = true

    /// 调用方自带播放队列时，跳过「同目录视频注入」这一步
    private let hasExplicitQueue: Bool

    private enum Side: Equatable {
        case brightness, volume

        var icon: String { self == .brightness ? "sun.max.fill" : "speaker.wave.2.fill" }
        var title: String { self == .brightness ? L("亮度") : L("音量") }
    }

    init(item: VideoItem, queue: [VideoItem] = [], mode: PlaybackMode = PlaybackPrefs.currentPlaybackMode, previewURL: URL? = nil) {
        _viewModel = StateObject(wrappedValue: PlayerViewModel(item: item, queue: queue, mode: mode, previewURL: previewURL))
        // 明确传了队列（如分割结果页）就不再拿整个文件夹覆盖
        hasExplicitQueue = !queue.isEmpty
        #if DEBUG
        // 截图钩子：直接以横屏布局（90°）进入播放页
        _rotationTurns = State(initialValue: UserDefaults.standard.bool(forKey: "forceLandscape") ? 1 : 0)
        #endif
    }

    var body: some View {
        GeometryReader { geo in
            // V6.21：整页按累计角度顺时针旋转，四态循环 0°→90°→180°→270°→360°(→0°)。
            // 90° / 270° 时把内容按横屏尺寸排版，转完刚好铺满竖屏屏幕；
            // 0° / 180° / 360° 时保持竖屏尺寸。用同一条视图链而不是 if/else 分支，
            // 换档不会重建 playerContent（AVPlayerLayer 不闪），角度插值始终顺时针。
            let swapped = isLandscape
            playerContent
                .frame(
                    width: swapped ? geo.size.height : geo.size.width,
                    height: swapped ? geo.size.width : geo.size.height
                )
                .rotationEffect(.degrees(rotationAngle))
                .frame(width: geo.size.width, height: geo.size.height)
        }
        .ignoresSafeArea()
        // 生命周期挂在最外层：切横竖屏只是换布局分支，不能触发 onDisappear，
        // 否则会立刻把横屏状态清掉（表现为点一下横屏马上弹回竖屏）。
        .overlay {
            if viewModel.preparingMedia {
                MediaPreparationIndicator(viewModel.mediaPreparation).padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            } else if let message = viewModel.preparationError {
                Text(message).padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .onAppear {
            AppStatusBar.setHidden(true, animated: false)
            // V3.2.1：暂停态控制层常驻，只有播放中才 3 秒自动隐藏
            scheduleAutoHide()
            // V6.36：进场按 UserDefaults 结算一次 PiP（唯一真源在 PiPController.applySettings）。
            // 真正兜底的是下面 willResignActive / didEnterBackground 的强制结算，
            // 不依赖 onAppear 是否触发。
            pip.applySettings()
            // 第二通道：把结算挂到 ViewModel 已验证会触发的 didEnterBackground observer，
            // 即使 SwiftUI 的 onReceive 没派发，切后台也一定按开关结算一次。
            let pipController = pip
            viewModel.onEnterBackground = { [weak pipController] in pipController?.applySettings() }
            pip.onRestoreUI = {
                withAnimation(.easeInOut(duration: 0.22)) { controlsVisible = true }
                scheduleAutoHide()
            }
            // V6.34：PiP 停止（含用户点小窗关闭）后，用 player 真实状态校正 UI 播放态
            pip.onDidStop = { [weak viewModel] in
                viewModel?.syncPlayingStateFromPlayer()
            }
        }
        .onDisappear {
            AppStatusBar.setHidden(false)
            autoHideTask?.cancel()
            // V6.49：退出前结束长按快进，避免下次进来还带着临时倍速
            cancelLongPressFastForward()
            viewModel.endFastForward()
            pip.stop()
            // V6.46：退出播放器前把进度落盘（比 deinit 更可靠的时机）
            viewModel.savePlaybackPosition()
        }
        .onChange(of: viewModel.isPlaying) { playing in
            // V3.2.1：暂停 → 计时取消并确保控件可见；继续播放 → 重新开始 3 秒计时
            if playing {
                scheduleAutoHide()
            } else {
                autoHideTask?.cancel()
                if !controlsVisible {
                    withAnimation(.easeInOut(duration: 0.22)) { controlsVisible = true }
                }
                if isLocked, !lockUIvisible {
                    withAnimation(.easeInOut(duration: 0.22)) { lockUIvisible = true }
                }
            }
        }
        // V6.51：单曲播放 / 列表播放放完即退出播放页，不停在最后一帧等用户手动返回
        .onChange(of: viewModel.didFinishPlayback) { finished in
            guard finished else { return }
            viewModel.savePlaybackPosition()
            viewModel.pause()
            dismiss()
        }
        .onChange(of: showRateSheet) { isShowing in
            if isShowing {
                autoHideTask?.cancel()
            } else {
                scheduleAutoHide()
            }
        }
        .onChange(of: showPlaybackConfigSheet) { isShowing in
            if isShowing {
                autoHideTask?.cancel()
            } else {
                scheduleAutoHide()
            }
        }
        // V6.33：PiP 激活时同步给 VM（切后台别暂停），并让控制层保持可见
        .onChange(of: pip.isActive) { active in
            viewModel.isPiPActive = active
            if active {
                autoHideTask?.cancel()
                withAnimation(.easeInOut(duration: 0.22)) { controlsVisible = true }
            } else {
                // V6.34：PiP 退出（含关闭小窗）时同步 UI 播放态与 player 真实 rate，
                // 避免「按钮显示播放、画面却是静帧」；与 onDidStop 双保险。
                viewModel.syncPlayingStateFromPlayer()
                scheduleAutoHide()
            }
        }
        // V6.36：在播放器内改开关时即时结算（applySettings 内含停窗）。
        // 注意：这只覆盖「视图在层级内」的路径；在 Me 设置页改开关的路径
        // 由下面两个生命周期通知兜底，那里才是必然触发的时机。
        .onChange(of: pictureInPicture) { _ in
            pip.applySettings()
        }
        .onChange(of: backgroundPlay) { _ in
            pip.applySettings()
        }
        .onChange(of: showCastSheet) { isShowing in
            // V6.16：投屏面板打开时别让底层控件自动隐藏；关闭后刷新一次路由状态
            if isShowing {
                autoHideTask?.cancel()
                viewModel.refreshAirPlayRoute(immediate: true)
            } else {
                scheduleAutoHide()
            }
        }
        .onChange(of: showMoreMenu) { isShowing in
            // V6.19：自绘菜单展开时同样冻结 3 秒自动隐藏，否则 topBar 被
            // allowsHitTesting(false) 摘掉，菜单项就点不动了（原来系统 Menu 踩的坑）。
            if isShowing {
                autoHideTask?.cancel()
            } else {
                scheduleAutoHide()
            }
        }
        .onChange(of: showLoopMenu) { isShowing in
            // V6.20：循环菜单同理 —— 展开时冻结自动隐藏，否则 3 秒后
            // bottomPanel 的 hit-testing 被关掉，四个选项就点不动了。
            if isShowing {
                autoHideTask?.cancel()
            } else {
                scheduleAutoHide()
            }
        }
        #if DEBUG
        .onAppear {
            if UserDefaults.standard.bool(forKey: "showRateSheet") { showRateSheet = true }
            if UserDefaults.standard.bool(forKey: "lockPlayer") { toggleLock() }
            if UserDefaults.standard.bool(forKey: "showCastSheet") { showCastSheet = true }
            if UserDefaults.standard.bool(forKey: "showLoopMenu") { showLoopMenu = true }
        }
        #endif
        .toast($toastMessage)
        .task {
            // V1.1.0：把同目录的视频注入队列，供列表循环 / 上一个下一个使用。
            if !hasExplicitQueue {
                viewModel.setQueue(library.videos(in: viewModel.item.folderID))
            }
            await viewModel.reloadDuration()
            brightness = Double(UIScreen.main.brightness)
            await volume.refreshWhenReady()
            // V6.23：拿到系统音量滑杆后立刻把 MPVolumeView 移出层级，
            // 否则 iOS 会一直抑制按物理音量键时的系统音量条。
            volumeViewMounted = false
            // V3.2.1：从列表进来默认直接播放（以前是暂停等用户点）
            if !viewModel.isPlaying { viewModel.play() }
        }
        // V6.17 / V6.21：投屏期间整页旋转会被镜像再摆一遍，一进入投屏就归正到 0°。
        // 直接赋值不走长动画：若从 270° 插值回 0°，画面会逆时针倒转一大圈。
        // V6.28：这条依赖 isCasting 的音频路由检测，从控制中心开镜像时可能滞后；
        // 下面再用生命周期通知兜底，不依赖任何投屏检测。
        .onChange(of: viewModel.isCasting) { casting in
            if casting, rotationTurns % 4 != 0 {
                rotationTurns = 0
            }
            // V6.33：投屏与小窗互斥，投屏时退出 PiP
            if casting { pip.stop() }
        }
        // V6.28：来源 2 最小修复 —— 失活 / 入后台就归正到 0°，早于镜像真正开始。
        // V6.38：交互式上滑（Home 手势）时系统对自动 PiP 的判定比这里更早，
        // 所以「上滑不进小窗」的真正保障是 onAppear / onChange 里 applySettings()
        // 在开关关闭时直接销毁 controller —— 系统里没有 PiP 控制器就无从拉起小窗。
        // 这两个通知里的结算作为兜底：保证任何路径下切后台前都按 UserDefaults
        // 当前状态结算一次，不依赖 onAppear / onChange / @AppStorage 是否刷新。
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            resetRotationForBackground()
            pip.applySettings()
            // V6.49：来电 / 切 App 时手势会被系统打断，主动收尾
            cancelLongPressFastForward()
            viewModel.endFastForward()
            // V6.46：App 挂起前把进度落盘（主线程仍活跃，是最早且可靠的时机）
            viewModel.savePlaybackPosition()
            // V6.39：App 挂起前（主线程仍活跃）先稳住音频会话与播放速率，
            // 比 didEnterBackground 的后台队列派发更早、更可靠。
            viewModel.ensureBackgroundAudio()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            resetRotationForBackground()
            // 双保险：若系统已开始拉起小窗，这里再结算一次并显式停窗。
            pip.applySettings()
        }
        .sheet(isPresented: $showCastSheet) {
            castSheet
                .presentationDetents([.height(260)])
                .presentationDragIndicator(.visible)
                .preferredColorScheme(.dark)
        }
        .sheet(isPresented: $showRateSheet) {
            rateSheet
                .presentationDetents([.height(210)])
                .presentationDragIndicator(.visible)
                .preferredColorScheme(.dark)
        }
        .sheet(isPresented: $showPlaybackConfigSheet) {
            playbackConfigSheet
                .presentationDetents([.height(300)])
                .presentationDragIndicator(.visible)
                .preferredColorScheme(.dark)
        }
    }

    private var playerContent: some View {
        ZStack {
            // 安全区统一由外层 GeometryReader 处理，子视图不再各自 ignoresSafeArea，
            // 否则横屏（整页旋转）时会被撑成竖屏尺寸。
            Color.black

            if let streaming = viewModel.streaming {
                StreamingSurface(streaming, player: viewModel.player, fill: viewModel.isAspectFill,
                                 preview: $viewModel.scrubPreview) { viewModel.streamingFailed($0) }
            } else {
                VideoLayerView(
                    player: viewModel.player,
                    videoGravity: viewModel.isAspectFill ? .resizeAspectFill : .resizeAspect,
                    onLayerReady: { layer in pip.attach(playerLayer: layer) }
                )
            }

            // 音频素材没有画面：给唱片 + 音符占位，别让用户对着黑屏以为播放坏了
            if viewModel.item.isAudio && !pip.isActive {
                VStack(spacing: 14) {
                    ZStack {
                        Circle()
                            .fill(.white.opacity(0.08))
                            .frame(width: 120, height: 120)
                        Image(systemName: "music.note")
                            .font(.system(size: 46, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.78))
                    }
                    Text(viewModel.item.title)
                        .font(.headline)
                        .foregroundStyle(.white.opacity(0.88))
                        .lineLimit(1)
                        .padding(.horizontal, 40)
                    Text(L("音频 · {1}", viewModel.item.duration.timecode))
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.5))
                }
                .allowsHitTesting(false)
            }

            // V6.33：PiP 激活时系统停止向原 layer 供帧，主界面用占位图盖住黑屏
            if pip.isActive {
                VStack(spacing: 12) {
                    Image(systemName: "rectangle.on.rectangle.angled")
                        .font(.system(size: 38))
                        .foregroundStyle(.white.opacity(0.6))
                    Text(L("正在小窗播放"))
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.7))
                }
            } else if viewModel.isExternalPlaybackActive {
                // V6.50：AirPlay 视频直出时画面在电视上，本地 layer 是黑的。
                // 不盖一层用户会以为「投了个黑屏」，也分不清到底连没连上。
                VStack(spacing: 10) {
                    Image(systemName: "airplayvideo")
                        .font(.system(size: 40))
                        .foregroundStyle(.white.opacity(0.7))
                    Text(L("正在电视上播放"))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white.opacity(0.85))
                    Text(L("画面已通过 AirPlay 送到电视，手机上的控件照常可用。"))
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.55))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 40)
                }
            }

            // V2.2：点画面切换控制层（显示时点一下隐藏，隐藏时点一下唤回）。
            // V2.4：锁定时屏幕触摸全部失效，只有解锁按钮可用。
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture {
                    if isLocked { toggleLockUI() } else { toggleControls() }
                }

            // V6.24：拖动进度条时 ViewModel 会先暂停，但别冒出这个大播放按钮
            if !viewModel.isPlaying, !viewModel.isScrubbing {
                Button {
                    bumpActivity()
                    viewModel.play()
                } label: {
                    Image(systemName: "play.fill")
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 76, height: 76)
                        .background(.black.opacity(0.45), in: Circle())
                }
                .buttonStyle(.plain)
                .opacity(controlsVisible && !isLocked ? 1 : 0)
                .allowsHitTesting(controlsVisible && !isLocked)
                // V6.36：sideControls 的左右半屏透明手势区（DragGesture minimumDistance:0）
                // 铺满全屏且未锁定时可点击，层级压在这个按钮之上，会把中心 tap 吞掉 ——
                // 表现为「暂停态中央大播放键点了没反应」。抬到最上层保证优先命中。
                .zIndex(10)
            }

            // V6.23：左右半屏滑动区不再跟随 controlsVisible 整体淡出 ——
            // 控件隐藏时也能直接滑动唤起调节 bar。bar 由 activeSide 单独控制显隐，
            // 锁按钮由 lockButtonVisible 单独控制；锁定时只留解锁按钮可点。
            sideControls
                .allowsHitTesting(isLocked ? lockUIvisible : true)

            // V6.23：MPVolumeView 按需挂载。iOS 只要它在 window 层级里就抑制系统音量 HUD，
            // 平时移除，按物理音量键时屏幕才会展示系统音量条；滑动调音量时临时挂回。
            if volumeViewMounted {
                SystemVolumeHost(controller: volume)
                    .frame(width: 240, height: 44)
                    .opacity(0.01)
                    .allowsHitTesting(false)
            }

            VStack(spacing: 0) {
                // V6.22：顶栏（返回 / 标题 / 旋转 / 更多）与 bottomPanel 一起跟随
                // controlsVisible 自动隐藏；锁定时顶栏始终隐藏。
                topBar
                    .opacity(topBarVisible ? 1 : 0)
                    .allowsHitTesting(topBarVisible)
                Spacer()
                bottomPanel
                    .opacity(isLocked ? (lockUIvisible ? 1 : 0) : (controlsVisible ? 1 : 0))
                    .allowsHitTesting(!isLocked && controlsVisible)
            }
        }
        // V6.19/V6.20：先铺「点外面收起」的透明遮罩（下层），再铺菜单（上层），
        // 两者都挂在 playerContent 上，横竖屏切换时会跟着整页一起旋转。
        .overlay {
            if showMoreMenu || showLoopMenu {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(.easeOut(duration: 0.16)) {
                            showMoreMenu = false
                            showLoopMenu = false
                        }
                    }
            }
        }
        .overlay(alignment: .topTrailing) {
            if showMoreMenu {
                moreMenu
                    .padding(.trailing, 16 + landscapeInset)
                    .padding(.top, (isLandscape ? 58 : 62) + 34 + 8)
                    .transition(.opacity)
            }
        }
        .overlay(alignment: .bottomLeading) {
            // 循环按钮在底部控制栏左侧，菜单向上弹、左边缘与按钮对齐
            if showLoopMenu {
                loopMenuPopup
                    .padding(.leading, 18 + landscapeInset)
                    .padding(.bottom, 120)
                    .transition(.opacity)
            }
        }
        // V6.49：长按快进的倍速提示 —— 顶部居中，不跟控件层一起自动隐藏
        .overlay(alignment: .top) {
            if let rate = viewModel.fastForwardRate {
                fastForwardHUD(rate)
                    .padding(.top, isLandscape ? 20 : 60)
            }
        }
        .animation(.easeInOut(duration: 0.15), value: viewModel.fastForwardRate)
        .animation(.easeInOut(duration: 0.22), value: controlsVisible)
        .animation(.easeInOut(duration: 0.22), value: lockUIvisible)
    }

    // MARK: - 更多弹层（V6.19）

    /// 自绘紧凑菜单：宽 176pt（系统 Menu 约 230pt），锚在右上角按钮正下方。
    /// 普通 SwiftUI Button，点击不再受系统菜单呈现 / 自动隐藏干扰。
    private var moreMenu: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                showMoreMenu = false
                viewModel.isAspectFill.toggle()
                bumpActivity()
                toastMessage = viewModel.isAspectFill
                    ? L("画面已改为填充")
                    : L("画面已改为适应")
            } label: {
                moreMenuItem(
                    icon: viewModel.isAspectFill ? "aspectratio" : "aspectratio.fill",
                    title: viewModel.isAspectFill ? L("画面改为适应") : L("画面改为填充")
                )
            }

            Rectangle().fill(Color.white.opacity(0.12)).frame(height: 0.5)

            Button {
                showMoreMenu = false
                showCastSheet = true
            } label: {
                moreMenuItem(icon: "airplayvideo", title: L("投屏"))
            }

            Rectangle().fill(Color.white.opacity(0.12)).frame(height: 0.5)

            // V6.31 / V6.33：配置入口改叫「其他 / Others」，弹出「后台播放 / 画中画」两个开关
            Button {
                showMoreMenu = false
                showPlaybackConfigSheet = true
            } label: {
                moreMenuItem(icon: "gearshape", title: L("其他"))
            }
        }
        .frame(width: 176)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
        .buttonStyle(.plain)
    }

    private func moreMenuItem(icon: String, title: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Theme.accent)
                .frame(width: 20)
            Text(title)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    // MARK: - 顶栏

    private var topBar: some View {
        HStack(alignment: .center, spacing: 12) {
            Button {
                viewModel.pause()
                dismiss()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(.white.opacity(0.14), in: Circle())
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(viewModel.item.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if hasExplicitQueue, let position = viewModel.queuePositionText {
                        Text(position)
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.white.opacity(0.9))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.white.opacity(0.18), in: Capsule())
                    }
                }
                Text("\(viewModel.item.source.displayName) · \(viewModel.item.fileSize.fileSizeText)")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.55))
            }

            Spacer()

            // V6.26：右上角「旋转」键，放在「⋯」左边。图标沿用设计稿的
            // rectangle.portrait.rotate（圆角矩形 + 两个对角弧箭头），但按实际
            // 行为校正：画面每次顺时针 +90°，而 symbol 自带的是逆时针箭头 ——
            // 先水平镜像把箭头翻成顺时针，再把整个图标顺时针转 90°
            // （竖矩形 → 横矩形）。变换只加在 Image 上，34×34 圆形底不变形。
            Button {
                bumpActivity()
                rotateClockwise()
            } label: {
                Image(systemName: "rectangle.portrait.rotate")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .scaleEffect(x: -1, y: 1)
                    .rotationEffect(.degrees(90))
                    .frame(width: 34, height: 34)
                    .background(.white.opacity(0.14), in: Circle())
            }
            .accessibilityLabel(L("旋转"))
            // 投屏中禁用旋转（整页旋转会跟着镜像出去），给个视觉提示
            .opacity(viewModel.isCasting ? 0.45 : 1)

            // V6.19：系统 Menu 的宽度由系统定死（≈230pt，占了大半屏），而且没有
            // isPresented —— 展开期间 3 秒自动隐藏照跑会把 topBar 摘掉，菜单项点击丢失。
            // 改成自绘弹层：宽度精确可控，点击是普通 Button，展开时冻结 autoHide。
            Button {
                withAnimation(.easeOut(duration: 0.16)) {
                    showLoopMenu = false
                    showMoreMenu.toggle()
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(.white.opacity(0.14), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .frame(width: 34, height: 34)
            .accessibilityLabel(L("更多"))
        }
        .padding(.horizontal, 16 + landscapeInset)
        // 顶栏整排（返回 / 标题 / 横屏 / 更多）整体下移到灵动岛下方：
        // iPhone 15 Pro Max 的安全区顶部是 59pt，灵动岛占 11~48pt，
        // 所以竖屏留 62pt、横屏（整页旋转后顶部变成物理左侧那条）留 58pt。
        .padding(.top, isLandscape ? 58 : 62)
        .padding(.bottom, 18)
        .background(
            LinearGradient(colors: [.black.opacity(0.65), .clear], startPoint: .top, endPoint: .bottom)
        )
    }

    // MARK: - 底部控制

    private var bottomPanel: some View {
        VStack(spacing: 10) {
            HStack {
                Text(viewModel.currentTime.timecode)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.8))
                Spacer()
                Text(viewModel.duration.timecode)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.55))
            }

            // V6.24：自绘细进度条 —— 系统 Slider 的白色圆 thumb 约 28pt 太大，
            // 且没有可靠的公开 API 调小；自绘后轨道 3pt / 圆点 10pt，触控区仍留 26pt。
            progressBar

            // V1.1.0：左侧循环模式 / 居中播放控制 / 右侧倍速，三段同排。
            ZStack {
                HStack {
                    loopMenu
                    Spacer()
                    speedButton
                }

                HStack(spacing: 14) {
                    transportButton(icon: "backward.end.fill", label: L("上一个")) {
                        bumpActivity()
                        viewModel.playPrevious()
                    }
                    transportButton(icon: "gobackward.10", label: L("倒退 10 秒")) {
                        bumpActivity()
                        viewModel.skip(by: -10)
                    }

                    Button {
                        bumpActivity()
                        viewModel.togglePlay()
                    } label: {
                        Image(systemName: viewModel.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 54, height: 54)
                            .background(Theme.accentGradient, in: Circle())
                    }
                    .accessibilityLabel(viewModel.isPlaying ? L("暂停") : L("播放"))

                    transportButton(icon: "goforward.10", label: L("前进 10 秒")) {
                        bumpActivity()
                        viewModel.skip(by: 10)
                    }
                    transportButton(icon: "forward.end.fill", label: L("下一个")) {
                        bumpActivity()
                        viewModel.playNext()
                    }
                }
            }
            .padding(.top, 2)
            // V2.5：锁模式下只保留进度条，运输控件（循环 / 播放键 / 倍速）整体隐藏。
            .opacity(isLocked ? 0 : 1)
            .allowsHitTesting(!isLocked)
        }
        .padding(.horizontal, 18 + landscapeInset)
        .padding(.top, 14)
        // V3.2.1：整块控制区上移（30 + 15 = 45pt）
        .padding(.bottom, 65)
        .background(
            LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom)
        )
    }

    /// V6.24：自绘进度条。系统 Slider 的白色圆 thumb 尺寸不可控（约 28pt），
    /// 且拖动时 periodic observer 会不断把 value 拽回播放位置；自绘配合
    /// ViewModel 的 scrub / seek 抑制窗口，尺寸与拖动行为都完全可控。
    private var progressBar: some View {
        GeometryReader { geo in
            let total = max(viewModel.duration, 0.1)
            let fraction = min(max(viewModel.currentTime / total, 0), 1)
            let width = max(geo.size.width, 1)
            let travel = max(width - 10, 1)
            let x = 5 + travel * fraction

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.white.opacity(0.22))
                    .frame(height: 3)
                Capsule()
                    .fill(Theme.accent)
                    .frame(width: max(x, 3), height: 3)
                Circle()
                    .fill(.white)
                    .frame(width: 10, height: 10)
                    .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                    // 仅圆点接收拖动，轨道上的手势即使经过圆点也不会接管。
                    .frame(width: 26, height: 26)
                    .contentShape(Circle())
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .named("playerProgress"))
                            .onChanged { drag in
                                if scrubStartFraction == nil {
                                    scrubStartFraction = fraction
                                    startScrubbing()
                                }
                                let delta = Double(drag.translation.width / travel)
                                let target = min(max((scrubStartFraction ?? fraction) + delta, 0), 1)
                                viewModel.scrub(to: target * total)
                            }
                            .onEnded { drag in
                                guard let start = scrubStartFraction else { return }
                                scrubStartFraction = nil
                                let delta = Double(drag.translation.width / travel)
                                finishScrubbing(at: min(max(start + delta, 0), 1) * total)
                            }
                    )
                    .offset(x: x - 13)
            }
            .frame(width: width, height: geo.size.height)
            .coordinateSpace(name: "playerProgress")
        }
        .frame(height: 26)
    }

    /// 开始拖动圆点：冻结 3 秒自动隐藏，并让 ViewModel 记住播放态后暂停。
    private func startScrubbing() {
        autoHideTask?.cancel()
        viewModel.beginScrub()
    }

    /// 松开：精确 seek 一次 → 按拖动前状态恢复播放 → 重新排自动隐藏。
    private func finishScrubbing(at seconds: Double) {
        viewModel.endScrub(at: seconds)
        scheduleAutoHide()
    }

    // MARK: - 旋转 / 投屏

    /// V6.28：来源 2 最小修复 —— App 失活 / 入后台时无条件把整页旋转归正到 0°。
    /// `isCasting` 靠音频路由 + `isExternalPlaybackActive` 推断，从控制中心开屏幕镜像时
    /// routeChange 通知可能滞后或在后台不派发，等检测到再归正，旋转态已经被镜像出去了。
    /// 生命周期通知不依赖任何投屏检测：下拉控制中心、上滑回桌面、切 App、来电都会
    /// 先触发 willResignActive / didEnterBackground，早于镜像真正开始。
    /// 代价：切 App 再回来播放页回到 0°，不再保留用户手动旋转的角度。
    private func resetRotationForBackground() {
        guard rotationTurns % 4 != 0 else { return }
        // 直接赋值、不走动画：否则从 270° 插值回 0° 会逆时针倒转一大圈。
        rotationTurns = 0
    }

    /// V6.21：整页顺时针 +90°，四态循环 0°(竖) → 90°(横) → 180°(竖) → 270°(横) → 360°(竖)。
    /// 次数单调递增不回绕，角度插值才是持续顺时针；若写成 turns % 4，
    /// 第四次会从 270° 倒着转回 0°，与「每次都顺时针」相反。
    private func rotateClockwise() {
        // V6.17：投屏（屏幕镜像 / AirPlay）时不让整页旋转 —— 镜像的是竖屏 framebuffer，
        // 电视上会把这层旋转再摆一遍，竖屏视频看起来就躺倒了。
        guard !viewModel.isCasting else {
            toastMessage = L("投屏时保持竖屏，电视画面才不会旋转")
            return
        }
        withAnimation(.easeInOut(duration: 0.3)) {
            rotationTurns += 1
        }
    }

    // MARK: - 控制层自动隐藏

    /// 每次操作都重置 3 秒计时；控制层隐藏时不重置（点一下才唤回）。
    private func bumpActivity() {
        guard controlsVisible, !isLocked, viewModel.isPlaying else { return }
        scheduleAutoHide()
    }

    /// V6.22：顶栏与底部控制栏同步 3 秒自动隐藏。V2.4 时横屏顶栏常驻是为了
    /// 方便随时退出全屏，但整页旋转后的横屏里返回 / 标题 / 旋转 / 更多会一直
    /// 压在画面上，和下方按键不同步；点一下画面即可唤回，退出路径不受影响。
    private var topBarVisible: Bool {
        !isLocked && controlsVisible
    }

    private func scheduleAutoHide() {
        autoHideTask?.cancel()
        // 暂停时按钮常驻，不排自动隐藏
        // V6.19/V6.20：任何面板 / 菜单展开时都不排自动隐藏，避免 onChange 的
        // cancel / schedule 先后顺序不同又把计时器重新点着。
        guard viewModel.isPlaying, controlsVisible, !isLocked,
              !showMoreMenu, !showLoopMenu, !showCastSheet, !showRateSheet else { return }
        autoHideTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled, viewModel.isPlaying else { return }
            withAnimation(.easeInOut(duration: 0.22)) {
                controlsVisible = false
            }
        }
    }

    /// V2.5：锁模式下只有锁按钮和进度条，3 秒无操作一起淡出。
    private func scheduleLockAutoHide() {
        autoHideTask?.cancel()
        guard viewModel.isPlaying, lockUIvisible else { return }
        autoHideTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled, viewModel.isPlaying else { return }
            withAnimation(.easeInOut(duration: 0.22)) {
                lockUIvisible = false
            }
        }
    }

    private func toggleLockUI() {
        if lockUIvisible {
            autoHideTask?.cancel()
            withAnimation(.easeInOut(duration: 0.22)) { lockUIvisible = false }
        } else {
            withAnimation(.easeInOut(duration: 0.22)) { lockUIvisible = true }
            scheduleLockAutoHide()
        }
    }

    private func toggleControls() {
        guard !isLocked else { return }
        if controlsVisible {
            autoHideTask?.cancel()
            withAnimation(.easeInOut(duration: 0.22)) { controlsVisible = false }
        } else {
            withAnimation(.easeInOut(duration: 0.22)) { controlsVisible = true }
            scheduleAutoHide()
        }
    }

    // MARK: - 左右侧亮度 / 音量

    /// V6.25：横屏是整页 rotationEffect(90° / 270°)，playerContent 的 leading
    /// 或 trailing 边会正好落在物理屏幕顶部 —— 灵动岛（药丸）就横在那条边
    /// 中部，贴边的锁按钮 / 返回键会被盖住。横屏时整块控制区左右各向画面
    /// 中间收 60pt；90° 与 270° 是镜像的，两侧一起收即可，不必判断朝向。
    /// 半屏滑动的「触控区」仍铺满全屏，只内收可见的按钮与调节条。
    private var landscapeInset: CGFloat { isLandscape ? 60 : 0 }

    private var sliderHeight: CGFloat { isLandscape ? 96 : 210 }

    private var lockButtonVisible: Bool {
        isLocked ? lockUIvisible : controlsVisible
    }

    /// V6.23：整个画面一分为二 —— 左半屏上下滑动调亮度、右半屏上下滑动调音量。
    /// 触控区铺满全高，不再局限于边缘 96pt 窄条；滑动时 bar 直接浮现，
    /// 不需要先点一下把控制层唤回来。锁按钮仍保持在左侧亮度条下方。
    private var sideControls: some View {
        ZStack(alignment: .topLeading) {
            HStack(spacing: 0) {
                sideZone(.brightness)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                sideZone(.volume)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            VStack(spacing: 16) {
                Color.clear.frame(width: 46, height: sliderHeight)
                lockButton
                    .opacity(lockButtonVisible ? 1 : 0)
                    .allowsHitTesting(lockButtonVisible)
            }
            .padding(.leading, 12 + landscapeInset)
            .padding(.top, isLandscape ? 64 : 92)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func sideValue(_ side: Side) -> Double {
        side == .brightness
            ? brightness
            : (volume.isAvailable ? Double(volume.value) : Double(viewModel.playerVolume))
    }

    /// 半屏透明触控区 + 只在竖直滑动时浮现的调节条。
    private func sideZone(_ side: Side) -> some View {
        let active = activeSide == side
        let value = sideValue(side)
        return ZStack(alignment: side == .brightness ? .leading : .trailing) {
            Color.clear.contentShape(Rectangle())
            sideSlider(side, active: active, value: value)
                .padding(.horizontal, 12 + landscapeInset)
                .opacity(active && !isLocked ? 1 : 0)
                .allowsHitTesting(false)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .gesture(sideDrag(side))
        // V6.23：不再依赖 controlsVisible —— 控件隐藏时滑动也能直接唤起 bar；
        // 只有锁定时让出触摸，交给解锁按钮 / 点画面唤回锁按钮。
        .allowsHitTesting(!isLocked)
        .accessibilityLabel(side.title)
        .accessibilityValue("\(Int(value * 100))%")
    }

    private func sideSlider(_ side: Side, active: Bool, value: Double) -> some View {
        VStack(spacing: 8) {
            Image(systemName: side.icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(active ? 0.95 : 0.35))

            GeometryReader { geo in
                ZStack(alignment: .bottom) {
                    Capsule()
                        .fill(.white.opacity(active ? 0.18 : 0.1))
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [Theme.accent, Theme.accentSecondary],
                                startPoint: .bottom, endPoint: .top
                            )
                        )
                        .frame(height: max(3, geo.size.height * CGFloat(min(max(value, 0), 1))))
                }
                .overlay(
                    Capsule().stroke(.white.opacity(active ? 0.28 : 0.12), lineWidth: 1)
                )
            }
            .frame(width: 6)

            Text("\(Int(value * 100))%")
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(.white.opacity(0.8))
                .opacity(active ? 1 : 0)
        }
        .frame(width: 46, height: sliderHeight)
    }

    private func sideDrag(_ side: Side) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { drag in
                guard !isLocked else { return }
                // V6.49：快进中 —— 后续移动一律吞掉，不改亮度 / 音量
                if viewModel.fastForwardRate != nil {
                    bumpActivity()
                    return
                }
                if dragStartValue == nil {
                    // V6.49：按下即起 0.35s 长按计时；一旦移动就取消，让位给滑动 / 点按
                    if !didArmLongPressForTouch {
                        didArmLongPressForTouch = true
                        scheduleLongPressFastForward()
                    }
                    let t = drag.translation
                    if abs(t.height) > 6 || abs(t.width) > 6 { cancelLongPressFastForward() }
                    // 只接竖直方向的滑动；横向划屏（想翻页 / 随便滑）不弹调节条
                    guard abs(t.height) > abs(t.width), abs(t.height) > 4 else { return }
                    if side == .volume {
                        // V6.23：滑动调音量期间把 MPVolumeView 挂回层级，改系统音量才生效；
                        // 同时读一次真实系统音量，避免上次按物理音量键后起点不准。
                        volumeViewMounted = true
                        volume.refresh()
                    }
                    dragStartValue = sideValue(side)
                    activeSide = side
                }
                bumpActivity()
                let base = dragStartValue ?? sideValue(side)
                let delta = Double(-drag.translation.height) / 190.0
                applySideValue(base + delta, to: side)
            }
            .onEnded { drag in
                // V6.49：松手收尾 —— 先记下是否在快进，结束时恢复原倍速
                let wasFastForwarding = viewModel.fastForwardRate != nil
                cancelLongPressFastForward()
                didArmLongPressForTouch = false
                if wasFastForwarding { viewModel.endFastForward() }
                let wasAdjusting = dragStartValue != nil
                dragStartValue = nil
                // V6.23：松开就移出层级，之后按物理音量键系统音量条能正常弹出
                if side == .volume { volumeViewMounted = false }
                // V6.23：半屏触控区盖住了下层的「点画面切换控件」，轻点在这里补回来
                if !wasAdjusting, !wasFastForwarding,
                   abs(drag.translation.height) < 6, abs(drag.translation.width) < 6,
                   !isLocked {
                    toggleControls()
                }
                let finished = side
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                    if activeSide == finished { activeSide = nil }
                }
            }
    }

    // MARK: - V6.49 长按快进

    /// 按住不动 0.35s 进入快进。计时期间只要手指移动就会被 cancelLongPressFastForward 取消，
    /// 所以竖向滑亮度 / 音量、轻点切控件都不受影响。
    /// 只在播放中生效：暂停时长按不应该突然开始播。
    private func scheduleLongPressFastForward() {
        // V6.51：设置里选了「关闭」就不起计时，长按画面退化成普通按住
        guard PlaybackPrefs.isLongPressFastForwardEnabled else { return }
        longPressTask?.cancel()
        longPressTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled, !isLocked, viewModel.isPlaying else { return }
            viewModel.beginFastForward()
            // 快进期间不让 3 秒计时把控件藏掉，松手时状态还在
            bumpActivity()
        }
    }

    private func cancelLongPressFastForward() {
        longPressTask?.cancel()
        longPressTask = nil
    }

    /// 快进中的倍速提示（如「2x」），出现 / 消失都不走控件层的显隐逻辑。
    private func fastForwardHUD(_ rate: Float) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "forward.fill")
                .font(.system(size: 12, weight: .bold))
            Text(PlaybackPrefs.longPressRateLabel(Double(rate)))
                .font(.system(size: 15, weight: .semibold).monospacedDigit())
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.black.opacity(0.55), in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.16), lineWidth: 0.5))
        .allowsHitTesting(false)
        .transition(.opacity)
    }

    /// V2.4：音量滑杆下方的锁按钮。锁定时图标变成开锁，且它是屏幕上唯一可点的元素。
    private var lockButton: some View {
        Button {
            toggleLock()
        } label: {
            Image(systemName: isLocked ? "lock.open.fill" : "lock.fill")
                .font(.system(size: 21, weight: .semibold))
                .foregroundStyle(isLocked ? Theme.accent : .white.opacity(0.92))
                .frame(width: 48, height: 48)
                .background(.black.opacity(isLocked ? 0.55 : 0.38), in: Circle())
                .overlay(
                    Circle().stroke(
                        isLocked ? Theme.accent.opacity(0.85) : Color.white.opacity(0.28),
                        lineWidth: 1
                    )
                )
        }
        .accessibilityLabel(isLocked ? L("解锁") : L("锁定"))
    }

    private func toggleLock() {
        withAnimation(.easeInOut(duration: 0.22)) {
            isLocked.toggle()
        }
        if isLocked {
            activeSide = nil
            withAnimation(.easeInOut(duration: 0.22)) {
                controlsVisible = false
                lockUIvisible = true
            }
            toastMessage = L("已锁定，点击锁图标解锁")
            scheduleLockAutoHide()
        } else {
            withAnimation(.easeInOut(duration: 0.22)) {
                controlsVisible = true
                lockUIvisible = true
            }
            scheduleAutoHide()
        }
    }

    private func applySideValue(_ raw: Double, to side: Side) {
        let clamped = min(max(raw, 0), 1)
        switch side {
        case .brightness:
            brightness = clamped
            UIScreen.main.brightness = CGFloat(clamped)
        case .volume:
            if volume.isAvailable {
                volume.set(Float(clamped))
            } else {
                viewModel.setVolume(Float(clamped))
            }
        }
    }

    /// 系统 Menu 从底部按钮向上弹时是倒序铺的（第一项最靠近按钮、在最下），
    /// 自绘时保持同一视觉顺序，不改动用户已经熟悉的排列。
    /// V6.51：菜单固定为 单曲播放 / 单曲循环 / 列表播放 / 列表循环
    private static let loopMenuModes: [PlaybackMode] = [.stopAtEnd, .repeatOne, .listOnce, .listLoop]

    /// V6.20：系统 Menu 没有 isPresented，展开期间 3 秒自动隐藏照跑，会把
    /// bottomPanel 的 hit-testing 关掉，四个选项就点不动了。改成自绘弹层 +
    /// 普通 SwiftUI Button，展开时由 onChange 冻结 autoHide。
    private var loopMenu: some View {
        Button {
            withAnimation(.easeOut(duration: 0.16)) {
                showMoreMenu = false
                showLoopMenu.toggle()
            }
        } label: {
            Image(systemName: viewModel.mode.icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: 38, height: 30)
                .background(Capsule().fill(.white.opacity(0.1)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L("循环模式：{1}", viewModel.mode.title))
    }

    /// 循环模式弹层：当前项打勾；点选后立刻收起、切换模式并给 toast 反馈。
    private var loopMenuPopup: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Self.loopMenuModes) { mode in
                Button {
                    showLoopMenu = false
                    viewModel.setMode(mode)
                    bumpActivity()
                    toastMessage = L("循环模式：{1}", mode.title)
                } label: {
                    loopMenuItem(mode: mode)
                }
                if mode != Self.loopMenuModes.last {
                    Rectangle().fill(Color.white.opacity(0.12)).frame(height: 0.5)
                }
            }
        }
        .frame(width: 196)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
        .buttonStyle(.plain)
    }

    private func loopMenuItem(mode: PlaybackMode) -> some View {
        HStack(spacing: 10) {
            Image(systemName: viewModel.mode == mode ? "checkmark" : mode.icon)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Theme.accent)
                .frame(width: 20)
            Text(mode.title)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .contentShape(Rectangle())
    }

    private var speedButton: some View {
        Button {
            bumpActivity()
            showRateSheet = true
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "speedometer")
                    .font(.system(size: 12, weight: .semibold))
                Text(viewModel.rateLabel)
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
            }
            .foregroundStyle(viewModel.rate == 1 ? .white.opacity(0.85) : Theme.accentSecondary)
            .frame(height: 30)
            .padding(.horizontal, 9)
            .background(Capsule().fill(.white.opacity(0.1)))
        }
        .accessibilityLabel(L("播放速度 {1}", viewModel.rateLabel))
    }

    /// V6.32：只保留居中的 AirPlay 图标 —— 点它弹系统路由面板选设备。
    /// 设备列表已删除：iOS 不开放枚举附近 AirPlay 设备，App 无法自绘可选列表。
    private var castSheet: some View {
        VStack(spacing: 14) {
            Text(L("投屏"))
                .font(.headline)
                .foregroundStyle(.white)

            // 系统路由面板：iOS 上唯一能列出附近接收端的入口，居中展示
            AirPlayRoutePicker { presenting in
                // 系统路由面板弹出时冻结自动隐藏；收起后读一次路由，提示文案立刻更新
                if presenting {
                    autoHideTask?.cancel()
                } else {
                    viewModel.refreshAirPlayRoute(immediate: true)
                    scheduleAutoHide()
                }
            }
            .frame(width: 56, height: 56)

            // V6.50：投屏已改成真正的 AirPlay 视频直出，画面会到电视上；
            // 只连了音箱时画面仍留手机，这里要说清楚，别让用户以为投屏坏了。
            if viewModel.isExternalPlaybackActive {
                Text(L("已连接电视，画面在电视上播放；手机可以当遥控器。"))
                    .font(.caption)
                    .foregroundStyle(Theme.accentSecondary.opacity(0.9))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            } else if viewModel.isAirPlaying {
                Text(L("已连接音箱，画面仍留在手机上。要在电视上看，请在列表里选择电视，或用控制中心的「屏幕镜像」。"))
                    .font(.caption)
                    .foregroundStyle(Theme.accentSecondary.opacity(0.9))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            } else {
                Text(L("点上面的 AirPlay 按钮，选择同一 Wi-Fi 下的电视或音箱；手机与电视需在同一网络。"))
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.6))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }

            Button(L("完成")) { showCastSheet = false }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.accentSecondary)
        }
        .padding(.top, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color.black.opacity(0.92))
        .onAppear { viewModel.refreshAirPlayRoute(immediate: true) }
    }

    private var rateSheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(L("播放速度"))
                    .font(.headline)
                    .foregroundStyle(.white)
                Spacer()
                Text(viewModel.rateLabel)
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(Theme.accentSecondary)
            }

            Slider(
                value: Binding(
                    get: { Double(viewModel.rate) },
                    set: {
                        viewModel.setRate(Float($0))
                    }
                ),
                in: Double(PlayerViewModel.minRate)...Double(PlayerViewModel.maxRate),
                step: 0.05
            )
            .tint(Theme.accent)

            HStack {
                Text("0.25x")
                Spacer()
                Text("1x")
                    .foregroundStyle(.white.opacity(0.9))
                Spacer()
                Text("5x")
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.white.opacity(0.5))
        }
        .padding(.horizontal, 22)
        .padding(.top, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color.black.opacity(0.92))
    }

    /// V6.31：播放与后台配置面板。两个开关都是纯设置持久化，不触发真实后台 / PiP。
    private var playbackConfigSheet: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(L("播放与后台"))
                .font(.headline)
                .foregroundStyle(.white)
                .padding(.bottom, 14)

            Toggle(L("后台"), isOn: $backgroundPlay)
                .tint(Theme.accent)
                .foregroundStyle(.white)
            Text(L("锁屏或切到后台后，声音继续播放"))
                .font(.caption)
                .foregroundStyle(.white.opacity(0.5))
                .padding(.leading, 2)

            Rectangle()
                .fill(Color.white.opacity(0.12))
                .frame(height: 0.5)
                .padding(.vertical, 14)

            Toggle(L("小窗口播放"), isOn: $pictureInPicture)
                .tint(Theme.accent)
                .foregroundStyle(.white)
            Text(L("切到后台时用小窗口继续播放画面"))
                .font(.caption)
                .foregroundStyle(.white.opacity(0.5))
                .padding(.leading, 2)

            // V6.36：手动入口也受开关约束 —— 关闭任一开关就不允许绕过设置进小窗。
            if backgroundPlay, pictureInPicture,
               PiPController.isSupported(), pip.isPossible, !pip.isActive {
                Button {
                    showPlaybackConfigSheet = false
                    pip.start()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "rectangle.on.rectangle.angled")
                        Text(L("启动小窗口播放"))
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.accentSecondary)
                }
                .padding(.top, 14)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 22)
        .padding(.top, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color.black.opacity(0.92))
    }

    private func transportButton(icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.white.opacity(0.88))
                .frame(width: 34, height: 34)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
    }

    private var emptyControl: some View {
        Color.clear.frame(width: 0, height: 0)
    }
}
