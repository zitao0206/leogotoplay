import SwiftUI
import LeogotoCoolKit

/// 首页容器：Library / Cut / Settings 三个 Tab（V2.0.1 起 List 在前），由 AppConfig 驱动。
/// V4.0：List / Cut 可以在 Mine → 设置里单独关掉。系统 TabView 在子页数量变化后会留下空白页，
/// 用 `.id` 强制重建又会把正在显示的设置弹窗一起关掉，所以改成自绘底部 Tab 栏：
/// 三个页面常驻、只切换显示与命中，切 Tab 也不会丢各自页面的状态。
struct RootTabView: View {
    private let config = AppConfig.current
    @State private var selection: AppConfig.Tab = RootTabView.initialTab()

    // V4.0：List / Cut 的显隐由 Mine → 设置页控制，两个 key 存本地
    /// V5.0：语言切换后整页重建，保证三个 Tab 同时换语言
    @ObservedObject private var language = IOSLanguageStore.cool

    // V6.9：订阅状态只剩「启动加载 + 回前台刷新」，Tab 上不再挂红点，
    // 未订阅的引导改成 Cut 首页「高级工具」卡片右上角的订阅入口。
    @ObservedObject private var subscription = LeoCoolSubscription.shared
    @Environment(\.scenePhase) private var scenePhase

    @AppStorage(TabPrefs.showListKey) private var showList = true
    @AppStorage(TabPrefs.showCutKey) private var showCut = true
    /// 系统启动图交给 App 后，用同款黑底 + logo 盖住首帧过渡；这段时间状态栏保持隐藏。
    @State private var showsLaunchCover = true
    /// 启动封面的计时从「App 真正 active」才开始，不能从视图创建就开始。
    /// 视图可能已经在系统原生启动图背后渲染，提前计时会让状态栏在原生启动图上冒出来。
    @State private var launchRevealStarted = false

    /// 默认落在配置里的第一个 Tab；Debug 下可用 `-startTab list` 启动参数直达某个 Tab，方便调试。
    private static func initialTab() -> AppConfig.Tab {
        #if DEBUG
        if let raw = UserDefaults.standard.string(forKey: "startTab"),
           let tab = AppConfig.Tab(rawValue: raw),
           AppConfig.current.visibleTabs.contains(tab) {
            return tab
        }
        #endif
        return AppConfig.current.visibleTabs.first ?? .mine
    }

    /// 当前实际展示的 Tab（设置页关掉的那个会被过滤掉，Mine 恒定保留）
    private var tabs: [AppConfig.Tab] {
        config.tabs.filter { tab in
            switch tab {
            case .list: return showList
            case .cut: return showCut
            case .mine: return true
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // 三个页面都常驻，切 Tab 不丢各自的导航栈 / 滚动位置
            ZStack {
                ForEach(AppConfig.Tab.allCases) { tab in
                    tabContent(tab)
                        .opacity(tab == selection ? 1 : 0)
                        .allowsHitTesting(tab == selection)
                        .accessibilityHidden(tab != selection)
                        .zIndex(tab == selection ? 1 : 0)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .id(language.currentCode)

            tabBar
        }
        // 设置里关掉当前所在 Tab 时，自动落到第一个可见 Tab
        .task {
            guard LeoCoolSubscription.isEnabled else { return }
            await subscription.start()
        }
        .onChange(of: scenePhase) { phase in
            guard phase == .active, LeoCoolSubscription.isEnabled else { return }
            Task { await subscription.refreshOnActive() }
        }
        .onChange(of: showList) { _ in ensureSelection() }
        .onChange(of: showCut) { _ in ensureSelection() }
        // V6.9：App 内跳 Tab（高级工具的「去订阅」、Cut 卡片右上角订阅入口）走通知，
        // 比 openURL 稳：自己开自己的 scheme 会被系统拦成「是否在 App 中打开」的确认框。
        .onReceive(NotificationCenter.default.publisher(for: .leocoolSwitchTab)) { note in
            guard let raw = note.userInfo?["tab"] as? String,
                  let tab = AppConfig.Tab(rawValue: raw),
                  tabs.contains(tab) else { return }
            selection = tab
        }
        // 深链：leogotoplay://cut / leogotoplay://list / leogotoplay://mine
        .onOpenURL { url in
            guard url.scheme == "leogotoplay",
                  let host = url.host,
                  let tab = AppConfig.Tab(rawValue: host),
                  tabs.contains(tab) else { return }
            selection = tab
        }
        .overlay {
            if showsLaunchCover {
                LaunchCoverView()
                    .transition(.opacity)
            }
        }
        // 系统启动图 + 首帧过渡期间都盖住状态栏，真正进入首页后再恢复。
        // 状态栏由 AppStatusBar 全局控制，避免 SwiftUI 首帧布局时闪一下。
        .task {
            // V6.51：视图可能在 App 还是 inactive 时就渲染了（系统原生启动图还在），
            // 所以先等 UIApplication 真正 active 再开始封面计时；最多等 2 秒兜底，
            // 避免个别启动路径一直收不到 active 回调而停在启动图。
            var waited = 0
            while UIApplication.shared.applicationState != .active, waited < 20 {
                try? await Task.sleep(nanoseconds: 100_000_000)
                waited += 1
            }
            await startLaunchReveal()
        }
    }

    /// V6.51：只有在 App 已经 active、系统原生启动图已经交接后，才开始封面停留计时。
    /// 否则 SwiftUI 视图会先于系统启动图消失而创建，计时提前跑完，状态栏会叠在黑底 Logo 上。
    @MainActor
    private func startLaunchReveal() async {
        guard showsLaunchCover, !launchRevealStarted else { return }
        launchRevealStarted = true
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        guard showsLaunchCover else { return }
        withAnimation(.easeOut(duration: 0.25)) {
            showsLaunchCover = false
        }
        // 等淡出彻底结束、覆盖层完全移除后再放状态栏，避免时间/状态栏叠在未退完的黑底上。
        try? await Task.sleep(nanoseconds: 750_000_000)
        AppStatusBar.setHidden(false)
    }

    // MARK: - 自绘底部 Tab 栏

    private var tabBar: some View {
        HStack(spacing: 0) {
            ForEach(tabs) { tab in
                Button {
                    guard tab != selection else { return }
                    selection = tab
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: tab.systemImage)
                            .font(.system(size: 20, weight: .regular))
                            .frame(height: 26)
                        Text(tab.title)
                            .font(.system(size: 10, weight: .medium))
                    }
                    .foregroundStyle(tab == selection ? Theme.accent : Color(uiColor: .secondaryLabel))
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(tab == selection ? [.isSelected] : [])
            }
        }
        .padding(.top, 8)
        .padding(.bottom, 2)
        .background {
            Rectangle()
                .fill(Theme.canvas)
                .overlay(alignment: .top) {
                    Rectangle()
                        .fill(Theme.inkStroke)
                        .frame(height: 0.5)
                }
                .ignoresSafeArea(edges: .bottom)
        }
    }

    private func ensureSelection() {
        guard !tabs.contains(selection) else { return }
        selection = tabs.first ?? .mine
    }

    @ViewBuilder
    private func tabContent(_ tab: AppConfig.Tab) -> some View {
        switch tab {
        case .cut:
            NavigationStack { CutHomeView() }
        case .list:
            NavigationStack { LibraryView() }
        case .mine:
            NavigationStack { SettingsView() }
        }
    }
}

/// 与系统 LaunchScreen 同款的黑底 + logo，用于遮住启动图切到首页的那一帧。
private struct LaunchCoverView: View {
    /// V6.51：系统启动图（UILaunchScreen）是把 LaunchImage 按原始 440×956 pt
    /// 居中后裁切，不做缩放；SwiftUI 里用 scaledToFill 会按安全区宽度重新缩放，
    /// 系统图和封面交接时 Logo 会突然变小、下移，看起来就是启动图“闪一下”。
    /// 这里改成和系统完全一致：固定 440×956、按屏幕中心居中、超出屏幕部分裁掉。
    private let designSize = CGSize(width: 440, height: 956)

    var body: some View {
        ZStack {
            Color.black
            Image("LaunchImage")
                .resizable()
                .frame(width: designSize.width, height: designSize.height)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .offset(y: LaunchCoverView.screenCenterOffset)
        .ignoresSafeArea()
    }

    /// RootTabView 的 overlay 拿到的是去掉安全区的高度，中心比整屏中心低
    /// (top - bottom) / 2；把它往左上抵消，才能和系统启动图完全重合。
    private static var screenCenterOffset: CGFloat {
        guard let window = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .flatMap({ $0.windows })
            .first(where: { $0.isKeyWindow }) else { return 0 }
        let insets = window.safeAreaInsets
        return (insets.bottom - insets.top) / 2
    }
}

extension Notification.Name {
    /// V6.9：App 内切 Tab，userInfo = ["tab": AppConfig.Tab.rawValue]
    static let leocoolSwitchTab = Notification.Name("leocool.switchTab")
}

/// 方便调用：切到某个 Tab
@MainActor
func switchTab(to tab: AppConfig.Tab) {
    NotificationCenter.default.post(
        name: .leocoolSwitchTab,
        object: nil,
        userInfo: ["tab": tab.rawValue]
    )
}
