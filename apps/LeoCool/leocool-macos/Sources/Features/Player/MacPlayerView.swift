import AVFoundation
import AppKit
import SwiftUI
import LeogotoCoolKit

struct MacPlayerView: View {
    @EnvironmentObject var library: LibraryStore
    @AppStorage(ExportSettings.autoLoopKey) var autoLoop = false

    @ObservedObject var session: MacPlayerSession

    @State var current: VideoItem
    /// 外部文件（Finder「打开方式」）直接用这个 URL 播放；普通库内视频为 nil
    @State var playbackURL: URL?
    @State var preparation: Task<Void, Never>?
    @State var scrubPreview: Double?
    @State var streaming: StreamingVideo?
    @State var mediaPreparation: Progress?
    @State var preparingMedia = false
    @State var preparationError: String?
    @State var player: AVPlayer
    /// 当前已应用的换片请求；单窗口复用时不重建视图，只换 AVPlayerItem
    @State var appliedRequestID: UUID?
    @State var isPlaying = false
    @State var progress: Double = 0
    @State var duration: Double
    @State var volume: Double = 1
    @State var rate: Double = 1
    @State var showSettings = false
    @State var showPlaylist = false
    @State var toast: String?

    /// 画面尺寸（素材原始尺寸，读取失败就按 16:9）
    @State var videoSize = CGSize(width: 16, height: 9)
    /// 旋转角度（0/90/180/270）与左右上下翻转
    @State var rotation = 0
    @State var flipH = false
    @State var flipV = false

    /// 控制面板：鼠标进出淡入淡出 + 自由拖动
    @State var pointerInside = true
    @State var panelOffset: CGSize = .zero
    @State var containerSize: CGSize = .zero
    let pointerTimer = Timer.publish(every: 0.06, on: .main, in: .common).autoconnect()
    @State var dragStartOffset: CGSize?
    @State var dragStartPoint: CGPoint?
    static let panelSize = CGSize(width: 520, height: 84)

    /// 全屏空闲自动隐藏：3 秒内无点击 / 无鼠标移动就把「操作面板 + 钉子」收起来
    @State var isFullscreen = false
    @State var controlsIdleHidden = false
    @State var lastActivity = Date()
    @State var lastPointerPoint = CGPoint(x: -1, y: -1)
    /// 指针是否已被我们藏起来（hide/unhide 必须成对，否则会漏到整个系统）
    @State var cursorHidden = false
    static let playerSpace = "playerSpace"

    /// 窗口置顶（「在最前」）
    @State var isPinned = false
    @State var pinHovering = false
    @State var window: NSWindow?

    @State var timeObserver: Any?
    @State var endObserver: NSObjectProtocol?

    // V6.52：记住播放位置 —— 换片后等 item 就绪再 seek，否则会被起播冲掉（同 iOS 的坑）
    @State var resumeObserver: NSKeyValueObservation?
    @State var resumeToken = 0
    @State var pendingResume: Double?
    /// 每 5 秒打点一次，兜住「直接 ⌘Q / 崩溃」这种不走 stop() 的退出
    @State var lastSavedSecond = -1

    init(item: VideoItem, playbackURL: URL? = nil, session: MacPlayerSession) {
        self.session = session
        _current = State(initialValue: item)
        _duration = State(initialValue: item.duration)
        _player = State(initialValue: AVPlayer())
        _pendingResume = State(initialValue: playbackURL == nil
            ? MacPlaybackPrefs.savedPosition(for: item.id) : nil)
        _playbackURL = State(initialValue: playbackURL)
        _appliedRequestID = State(initialValue: session.request.id)
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.ignoresSafeArea()

                if current.isAudio {
                    audioCanvas
                } else {
                    videoCanvas
                }

                // 单击播放/暂停，双击进入或退出全屏（面板、侧边栏盖在上层，不会被误触）
                MacPlayerClickCatcher(
                    onSingleClick: {
                        lastActivity = Date()
                        controlsIdleHidden = false
                        isPlaying ? pause() : play()
                    },
                    onDoubleClick: {
                        lastActivity = Date()
                        controlsIdleHidden = false
                        toggleFullscreen()
                    }
                )

                VStack(spacing: 0) {
                    // 全屏空闲时标题也跟着收起，模拟「只看画面」
                    titleBar
                        .opacity(isFullscreen && controlsIdleHidden ? 0 : 1)
                        .animation(.easeOut(duration: 0.2), value: controlsIdleHidden)
                        .allowsHitTesting(false)
                    Spacer(minLength: 0)
                }

                controlPanelLayer(in: geo.size)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 28)
                    .offset(panelOffset)

                // 空格键挂在根视图而不是控制面板里：面板 3 秒无操作会自动隐藏，
                // 快捷键跟着宿主一起失效，用户按空格完全没反应。放到常驻层就一直在。
                Button("") {
                    lastActivity = Date()
                    controlsIdleHidden = false
                    isPlaying ? pause() : play()
                }
                .keyboardShortcut(.space, modifiers: [])
                .buttonStyle(.plain)
                .frame(width: 0, height: 0)
                .opacity(0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)

                if showPlaylist {
                    Color.black.opacity(0.001)
                        .ignoresSafeArea()
                        .onTapGesture { showPlaylist = false }
                    HStack(spacing: 0) {
                        Spacer(minLength: 0)
                        playlistSidebar
                            .transition(.move(edge: .trailing))
                    }
                    .animation(.easeInOut(duration: 0.22), value: showPlaylist)
                }

                if showSettings {
                    // 点空白处收起
                    Color.black.opacity(0.001)
                        .ignoresSafeArea()
                        .onTapGesture { showSettings = false }
                    settingsPanel
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                        .padding(.trailing, 26)
                        .padding(.bottom, 132)
                        .transition(.opacity)
                }
            }
            .overlay(alignment: .topTrailing) {
                pinButton
                    .ignoresSafeArea(edges: .top)
            }
            .coordinateSpace(name: Self.playerSpace)
            .overlay(alignment: .bottomTrailing) {
                if let toast {
                    Text(toast)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(.black.opacity(0.75), in: Capsule())
                        .padding(18)
                        .transition(.opacity)
                }
            }
        }
        .ignoresSafeArea()
        .background(MacPlayerWindowReader { window = $0 })
        .onReceive(pointerTimer) { _ in pollPointer() }
        .onReceive(NotificationCenter.default.publisher(for: .macPlayerWindowWillClose)) { note in
            guard let closing = note.object as? NSWindow, closing === window else { return }
            pause()
        }
        .onReceive(session.$request) { request in
            applySessionRequest(request)
        }
        .overlay {
            if preparingMedia {
                MediaPreparationIndicator(mediaPreparation).padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            } else if let message = preparationError {
                Text(message).padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first(where: {
                $0.isFileURL && !$0.hasDirectoryPath && MacLibraryView.isSupportedMediaFile($0)
            }) else { return false }
            showPlaylist = false
            showSettings = false
            MacPlayerWindowManager.shared.openExternal(url: url, library: library, reload: true)
            return true
        }
        .onAppear {
            start()
            applySessionRequestIfNeeded()
        }
        .onDisappear(perform: stop)
        .onChange(of: volume) { newValue in
            player.volume = Float(newValue)
        }
        .onChange(of: rate) { newValue in
            if isPlaying { player.rate = Float(newValue) }
        }
        .modifier(MacPlayerKeyMonitor(
            onSeek: { seek(by: $0) },
            onVolume: { adjustVolume(by: $0) },
            onFullscreen: { toggleFullscreen() }
        ))
    }

    // MARK: - 画面

    /// 音频没有画面：给一块「唱片 + 标题 + 时长」的占位，而不是一片黑
    var audioCanvas: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(Color.white.opacity(0.07))
                    .frame(width: 176, height: 176)
                Circle()
                    .stroke(Color.white.opacity(0.12), lineWidth: 1)
                    .frame(width: 176, height: 176)
                Image(systemName: "music.note")
                    .font(.system(size: 76, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
            }
            Text(current.title)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(2)
                .multilineTextAlignment(.center)
            Text("\(current.isAudio ? "音频" : "视频") · \(audioDurationText)")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.5))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 40)
        .allowsHitTesting(false)
    }

    var audioDurationText: String {
        let total = Int((duration > 0 ? duration : current.duration).rounded())
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, seconds)
            : String(format: "%02d:%02d", minutes, seconds)
    }

    /// 画面按素材原始比例缩放；旋转 90°/270° 时按旋转后的宽高来算，避免被裁掉
    var videoCanvas: some View {
        GeometryReader { geo in
            let filled = filledVideoSize(in: geo.size)
            Group {
                if let streaming {
                    StreamingSurface(streaming, player: player, fill: true, preview: $scrubPreview) {
                        isPlaying = false
                        preparationError = $0.localizedDescription
                    }
                } else {
                    MacPlayerSurface(player: player)
                }
            }
                .frame(width: filled.width, height: filled.height)
                .rotationEffect(.degrees(Double(rotation)))
                .scaleEffect(x: flipH ? -1 : 1, y: flipV ? -1 : 1)
                .frame(width: geo.size.width, height: geo.size.height)
        }
        .ignoresSafeArea()
        .clipped()
        .allowsHitTesting(false)
    }

    func filledVideoSize(in container: CGSize) -> CGSize {
        let source = videoSize.width > 0 && videoSize.height > 0
            ? videoSize
            : CGSize(width: 16, height: 9)
        let swapped = rotation == 90 || rotation == 270
        let visualWidth = swapped ? source.height : source.width
        let visualHeight = swapped ? source.width : source.height
        // 铺满窗口：取较大的缩放比例，多出来的部分裁掉，不再留上下黑边
        let scale = max(container.width / visualWidth, container.height / visualHeight)
        return CGSize(width: source.width * scale, height: source.height * scale)
    }
}

// MARK: - 播放器方向键监听

/// 播放窗口里：左右方向键快退 / 快进 5 秒，上下方向键调音量，回车切换全屏。
/// 只接管当前播放窗口，文字输入框聚焦或带 ⌘ / ⌥ / ⌃ 的组合键原样放行。
struct MacPlayerKeyMonitor: ViewModifier {
    let onSeek: (Double) -> Void
    let onVolume: (Double) -> Void
    let onFullscreen: () -> Void
    @State private var monitor: Any?

    func body(content: Content) -> some View {
        content
            .onAppear {
                guard monitor == nil else { return }
                monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                    guard let window = event.window ?? NSApp.keyWindow,
                          window.identifier == MacPlayerWindowManager.windowIdentifier,
                          window.attachedSheet == nil else { return event }
                    let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                    if flags.contains(.command) || flags.contains(.option) || flags.contains(.control) {
                        return event
                    }
                    if window.firstResponder is NSTextView { return event }
                    switch event.keyCode {
                    case 123: // ←
                        onSeek(-5)
                        return nil
                    case 124: // →
                        onSeek(5)
                        return nil
                    case 125: // ↓
                        onVolume(-0.1)
                        return nil
                    case 126: // ↑
                        onVolume(0.1)
                        return nil
                    case 36, 76: // Return / 小键盘 Enter
                        onFullscreen()
                        return nil
                    default:
                        return event
                    }
                }
            }
            .onDisappear {
                if let monitor { NSEvent.removeMonitor(monitor) }
                monitor = nil
            }
    }
}
