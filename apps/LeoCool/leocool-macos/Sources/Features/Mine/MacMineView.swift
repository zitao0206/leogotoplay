import AppKit
import StoreKit
import SwiftUI
import LeogotoCoolKit
import LeoUI

/// macOS 设置页（V4.3.4 起：功能选择 + 语言 + 设置项；登录/注册已移除）。
struct MacMineView: View {
    @EnvironmentObject private var library: LibraryStore
    // V4.0：功能选择（Library / Cut 至少留一个），侧栏按这里实时过滤
    @AppStorage("library.hideInfoCard") private var hideInfoCard = false
    @AppStorage(MacTabPrefs.showListKey) private var showLibrary = true
    @AppStorage(MacTabPrefs.showCutKey) private var showCut = true
    // V6.52：Library 专属 —— 记住每个视频上次看到的位置
    @AppStorage(MacPlaybackPrefs.rememberPositionKey) private var rememberPosition = false
    // 标题后是否显示真实文件扩展名，默认开
    @AppStorage(MacLibraryDisplayPrefs.hidesExtensionsKey) private var hidesFileExtensions = false
    // Cut 导出标题右侧的素材名选择按钮，默认关闭
    @AppStorage(MacExportPrefs.saveSettingsKey) private var saveExportSettings = true

    /// 本地缓存（缩略图目录）当前占用，进来后每 2 秒刷新一次
    @State private var cacheBytes: Int64 = 0

    // V4.3：语言选择（默认 English，切换后整站文案即时换成对应语言）
    @ObservedObject private var language = MacLanguageStore.cool

    // V4.2：隐私政策 / 用户协议 内置文本页；V6.2：联系作者走 mailto，评分走 StoreKit
    @State private var showLanguage = false
    @State private var showContact = false
    @State private var showPrivacy = false
    @State private var showTerms = false
    @State private var infoPage: CoolInfoPage?
    @State private var reviewUnavailable = false
    @State private var toast: String?
    @State private var toastToken = 0
    @State private var isCheckingUpdate = false

    /// 版本号取自 Info.plist 的 MARKETING_VERSION，不写死；V6.8 起不再拼内部构建号
    private var appVersionText: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "0.0.0"
        return "v\(short)"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                // 订阅功能已关闭：这里不再渲染 MacSubscriptionCardView
                globalCard
                libraryCard
                cutCard
                settingsCard
            }
            .padding(MacTheme.pagePadding)
        }
        .background(MacTheme.canvas)
        .sheet(isPresented: $showLanguage) {
            InterfaceLanguageListSheet(
                store: MacLanguageStore.cool,
                style: .init(
                    background: MacTheme.canvas,
                    rowBackground: MacTheme.surface,
                    primaryText: .primary,
                    secondaryText: .secondary,
                    accent: MacTheme.accent,
                    hairline: Color.secondary.opacity(0.15),
                    title: T("界面语言"),
                    doneTitle: T("完成"),
                    note: T("切换后整个 App 立即生效，语言会记在本机。"),
                    currentTitle: T("当前")
                ),
                searchPlaceholder: T("搜索语言"),
                systemTitle: T("跟随系统")
            )
        }
        .sheet(isPresented: $showPrivacy) {
            MacLegalSheet(title: T("隐私政策"), bodyText: MacLegal.privacyPolicy)
        }
        .sheet(isPresented: $showTerms) {
            MacLegalSheet(title: T("用户协议"), bodyText: MacLegal.terms)
        }
        .sheet(item: $infoPage) { page in
            CoolInfoView(page, localize: { T($0) })
                .tint(MacTheme.accent)
        }
        .alert(T("暂时无法打开评分"), isPresented: $reviewUnavailable) {
            Button(T("关闭"), role: .cancel) {}
        }
        .alert(T("联系作者"), isPresented: $showContact) {
            Button(T("取消"), role: .cancel) {}
            Button(T("复制")) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(MacLegal.contactEmail, forType: .string)
                showToast(T("邮箱已复制"))
            }
        } message: {
            Text(MacLegal.contactEmail)
        }
        .overlay(alignment: .bottom) {
            if let toast {
                Text(toast)
                    .font(.callout)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.black.opacity(0.85), in: Capsule())
                    .overlay(Capsule().stroke(Color.white.opacity(0.1), lineWidth: 1))
                    .padding(.bottom, 22)
            }
        }
        .task {
            #if DEBUG
            // 调试钩子：-mineShowPolicy / -mineShowTerms / -mineShowLanguage 直接弹出对应页，省去手点
            // V4.3.1：只在一次启动里消费一次，来回切 Tab 不再反复弹
            Self.consumeDebugSheetHooks(privacy: $showPrivacy, terms: $showTerms, language: $showLanguage)
            #endif
            // 「实时」显示缓存大小：浏览视频会不断生成缩略图，所以边看边刷
            while !Task.isCancelled {
                cacheBytes = Self.thumbnailCacheSize()
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    #if DEBUG
    private static var debugSheetHooksConsumed = false

    /// 只在首个 Mine 页面出现时执行一次；判断用启动参数而不是 UserDefaults，避免标记被持久化后每次都弹。
    private static func consumeDebugSheetHooks(privacy: Binding<Bool>, terms: Binding<Bool>, language: Binding<Bool>) {
        guard !debugSheetHooksConsumed else { return }
        debugSheetHooksConsumed = true
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-mineShowPolicy") { privacy.wrappedValue = true }
        if args.contains("-mineShowTerms") { terms.wrappedValue = true }
        if args.contains("-mineShowLanguage") { language.wrappedValue = true }
    }
    #endif

    // MARK: - 全局设置（V6.52：界面语言 + 本地缓存合并为一张卡，与 iOS 设置页对齐）

    private var globalCard: some View {
        settingCard(T("全局设置")) {
            // V6.1：改成点开独立列表页选择（英文最上、中文最下）
            settingRow(T("界面语言")) {
                Button {
                    showLanguage = true
                } label: {
                    HStack(spacing: 8) {
                        Text(language.currentOption?.displayName ?? language.current.label)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color(nsColor: .textBackgroundColor))
                    )
                }
                .buttonStyle(.plain)
            }

            Divider()

            // V6.52：本地缓存紧跟在界面语言下面，同一个「全局设置」section
            settingRow(T("本地缓存")) {
                HStack(spacing: 10) {
                    Text(cacheBytes.fileSizeText)
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                    linkButton(T("清理")) {
                        library.clearThumbnailCache()
                        MacImageCache.clear()
                        cacheBytes = Self.thumbnailCacheSize()
                    }
                }
            }
        }
    }

    // MARK: - 其他（对齐 LeoDrop：关于 / 支持 / 联系 / 打分 / 法务 / 版本）

    private var settingsCard: some View {
        settingCard(T("其他")) {
            settingRow(T("关于 LeoCool")) {
                linkButton(T("查看")) { infoPage = .about }
            }

            Divider()

            settingRow(T("支持开发者")) {
                linkButton(T("赞赏")) { infoPage = .support }
            }

            Divider()

            settingRow(T("联系作者")) {
                linkButton(T("查看")) { showContact = true }
            }

            Divider()

            settingRow(T("给 App 打分")) {
                linkButton("App Store") { openReviewPage() }
            }

            Divider()

            settingRow(T("隐私政策")) {
                linkButton(T("查看")) { showPrivacy = true }
            }

            Divider()

            settingRow(T("用户协议")) {
                linkButton(T("查看")) { showTerms = true }
            }

            Divider()

            settingRow(T("版本号")) {
                HStack(spacing: 10) {
                    Text(appVersionText)
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.primary)
                    linkButton(T("检查更新")) { checkUpdate() }
                }
            }
        }
    }

    /// V6.52：Library / Cut 拆成两张卡（对齐 iOS 的「Library设置 / Cut设置」两个 Section）
    private var libraryCard: some View {
        settingCard(T("视频库设置")) {
            settingRow(T("启用此 Tab")) {
                Toggle("", isOn: $showLibrary)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    // Cut 已经关了就不能再关 Library（否则侧栏空掉）
                    .disabled(!showCut)
            }

            Divider()

            settingRow(T("记住播放位置")) {
                Toggle("", isOn: $rememberPosition)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }

            Divider()

            settingRow(T("隐藏信息卡片")) {
                Toggle("", isOn: $hideInfoCard)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }

            Divider()

            settingRow(T("隐藏文件扩展名")) {
                Toggle("", isOn: $hidesFileExtensions)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
        }
    }

    private var cutCard: some View {
        settingCard(T("剪辑台设置")) {
            settingRow(T("启用此 Tab")) {
                Toggle("", isOn: $showCut)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .disabled(!showLibrary)
            }

            Divider()

            settingRow(T("保存导出参数")) {
                Toggle("", isOn: Binding(
                    get: { saveExportSettings },
                    set: { newValue in
                        saveExportSettings = newValue
                        // 关闭即清掉旧缓存，避免下次重新打开时又冒出来
                        if !newValue { MacExportOptions.clearSavedSettings() }
                    }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
            }
        }
    }

    /// 统一的卡片外壳：标题画在卡片外面、卡片正上方，卡里只放行内容
    /// —— 和 iOS 的 Section header 一个意思，macOS 上卡内标题会让人以为标题也是一行设置。
    private func settingCard<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 4)
            VStack(alignment: .leading, spacing: 0) {
                content()
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 缩略图目录的磁盘占用（缓存「有多大」就是它 + 少量内存缓存）
    private static func thumbnailCacheSize() -> Int64 {
        let fm = FileManager.default
        guard let files = fm.enumerator(
            at: VideoFileStore.shared.thumbnailDirectory,
            includingPropertiesForKeys: [.fileSizeKey]
        ) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in files {
            if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                total += Int64(size)
            }
        }
        return total
    }

    private func linkButton(_ title: String, action: @escaping () -> Void) -> some View {
        // 右侧动作统一橘红（系统 .link 会跟着 Appearance 变成蓝/灰），与 iOS 一致。
        Button(action: action) {
            Text(title).foregroundStyle(MacTheme.accent)
        }
        .buttonStyle(.plain)
        .contentShape(Rectangle())
    }

    /// 邮件反馈：一个 mailto 就够，带上主题方便筛反馈
    /// 评分：与 LeoDrop 一致，走 App Store 的「写评价」页；拿不到 App ID 时给提示。
    private func openReviewPage() {
        Task { @MainActor in
            guard let url = await CoolInfoPage.reviewURL(), NSWorkspace.shared.open(url) else {
                reviewUnavailable = true
                return
            }
        }
    }

    /// 通过 App Store 查询真实版本，避免在未上架或查询失败时谎报“已是最新”。
    private func checkUpdate() {
        guard !isCheckingUpdate else { return }
        guard let bundleID = Bundle.main.bundleIdentifier,
              var components = URLComponents(string: "https://itunes.apple.com/lookup") else { return }
        components.queryItems = [
            URLQueryItem(name: "bundleId", value: bundleID),
            URLQueryItem(name: "entity", value: "macSoftware")
        ]
        guard let url = components.url else { return }

        isCheckingUpdate = true
        Task { @MainActor in
            defer { isCheckingUpdate = false }
            do {
                let (data, _) = try await URLSession.shared.data(from: url)
                let response = try JSONDecoder().decode(AppStoreLookupResponse.self, from: data)
                guard let app = response.results.first(where: { $0.kind == "mac-software" }) else {
                    showToast(T("当前版本尚未在 Mac App Store 上架，暂时无法检查更新。"))
                    return
                }
                if let remote = app.version,
                   remote.compare(appVersionText.replacingOccurrences(of: "v", with: ""), options: .numeric) == .orderedDescending {
                    showToast(T("发现新版本 {1}，正在打开 App Store。", "v\(remote)"))
                    if let urlString = app.trackViewURL, let storeURL = URL(string: urlString) {
                        NSWorkspace.shared.open(storeURL)
                    }
                } else {
                    showToast(T("当前已是最新版本 {1}", appVersionText))
                }
            } catch {
                showToast(T("检查更新失败，请稍后再试。"))
            }
        }
    }

    private func showToast(_ text: String) {
        toastToken += 1
        let token = toastToken
        toast = text
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if toastToken == token { toast = nil }
        }
    }

    private func settingRow<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack {
            // V6.52：行文字比系统 .callout（13pt）大 2 号
            Text(title).font(.system(size: 15)).foregroundStyle(.primary)
            Spacer()
            content()
        }
        .padding(.vertical, 10)
    }

private struct AppStoreLookupResponse: Decodable {
    let results: [AppStoreLookupItem]
}

private struct AppStoreLookupItem: Decodable {
    let kind: String?
    let version: String?
    let trackViewURL: String?

    enum CodingKeys: String, CodingKey {
        case kind
        case version
        case trackViewURL = "trackViewUrl"
    }
}

}
