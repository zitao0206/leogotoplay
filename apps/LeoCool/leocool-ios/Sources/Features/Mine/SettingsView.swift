import StoreKit
import SwiftUI
import LeogotoCoolKit

/// iOS「Settings」页（V5.0）：与 macOS 端保持一致。
/// 全局设置（界面语言 / 本地缓存）/ Library 设置 / Cut 设置 / 隐私政策 / 用户协议 / 评分 / 版本 / 关于。
/// 登录注册、账号卡片、视频库统计卡片已全部移除。
struct SettingsView: View {
    @EnvironmentObject private var library: LibraryStore

    @ObservedObject private var language = IOSLanguageStore.shared

    // 订阅功能已关闭（LeoCoolSubscription.isEnabled = false）：Me 页不再渲染订阅卡片，也不再启动 StoreKit。

    // 功能选择：Library / Cut 至少留一个
    @AppStorage(TabPrefs.showListKey) private var showLibrary = true
    @AppStorage(TabPrefs.showCutKey) private var showCut = true

    // V6.31：Library 专属设置（播放与后台），与播放器共用同一组 key
    @AppStorage(PlaybackPrefs.backgroundPlayKey) private var backgroundPlay = false
    @AppStorage(PlaybackPrefs.pictureInPictureKey) private var pictureInPicture = false
    // V6.46：记住播放位置（装机默认关）
    @AppStorage(PlaybackPrefs.rememberPositionKey) private var rememberPosition = false
    // V6.49：长按快进倍速（装机默认 2x），播放器每次长按现读，改完立刻生效
    @AppStorage(PlaybackPrefs.longPressRateKey) private var longPressRate = PlaybackPrefs.defaultLongPressRate
    // V6.31：Cut 专属设置 —— 剪辑默认导出落点
    @AppStorage(PlaybackPrefs.exportDestinationKey) private var exportDestination = IOSExportDestination.album.rawValue

    @State private var cacheBytes: Int64 = 0
    @State private var showPrivacy = false
    @State private var showTerms = false
    @State private var infoPage: CoolInfoPage?
    @State private var reviewUnavailable = false
    @State private var toastMessage: String?

    /// V6.8：只显示语义版本（v1.0 / v1.0.1），不再把内部构建号拼在后面
    private var appVersionText: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "0.0.0"
        return "v\(short)"
    }

    var body: some View {
        Form {
            globalSection
            librarySection
            cutSection
            aboutSection
        }
        .scrollContentBackground(.hidden)
        .background(Theme.canvas)
        .navigationTitle("Me")
        .navigationBarTitleDisplayMode(.inline)
        .toast($toastMessage)
        .sheet(isPresented: $showPrivacy) {
            LegalTextView(title: L("隐私政策"), bodyText: IOSLegal.privacyPolicy)
        }
        .sheet(isPresented: $showTerms) {
            LegalTextView(title: L("用户协议"), bodyText: IOSLegal.terms)
        }
        .sheet(item: $infoPage) { page in
            CoolInfoView(page, localize: { L($0) })
                .tint(Theme.accent)
        }
        .alert(L("暂时无法打开评分"), isPresented: $reviewUnavailable) {
            Button(L("关闭"), role: .cancel) {}
        }
        .task {
            // 本地缓存实时显示：浏览视频会不断生成缩略图，2 秒刷一次
            while !Task.isCancelled {
                cacheBytes = Self.thumbnailCacheSize()
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    // MARK: - 全局设置（V6.43：界面语言 + 本地缓存合并为一个 Section）

    private var globalSection: some View {
        Section {
            // V6.0：改成单独的语言页 + 列表选择（英文在最上、中文在最下）
            NavigationLink {
                LanguageSettingsView()
            } label: {
                HStack {
                    Text(L("界面语言"))
                    Spacer()
                    Text(language.current.label)
                        .foregroundStyle(.secondary)
                }
            }
            // V6.43：本地缓存（含清理按钮）紧跟在界面语言下面，同一 Section
            HStack {
                Text(L("本地缓存"))
                Spacer()
                Text(cacheBytes.fileSizeText)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Button(L("清理")) {
                    library.clearThumbnailCache()
                    ImageCache.clear()
                    cacheBytes = Self.thumbnailCacheSize()
                    toastMessage = L("缩略图缓存已清理")
                }
                .buttonStyle(.borderless)
            }
        } header: {
            Text(L("全局设置"))
        }
    }

    // MARK: - Library 功能与专属设置（V6.31：一个 Section）

    private var librarySection: some View {
        Section {
            Toggle(L("启用视频库"), isOn: Binding(
                get: { showLibrary },
                set: { newValue in
                    // 至少要留一个 Tab
                    if !newValue && !showCut {
                        toastMessage = L("至少要保留一个入口")
                        return
                    }
                    showLibrary = newValue
                }
            ))
            // Library 专属：播放与后台
            Toggle(L("后台"), isOn: $backgroundPlay)
            Toggle(L("小窗口播放"), isOn: $pictureInPicture)
            Toggle(L("记住播放位置"), isOn: $rememberPosition)
            // V6.49：长按快进 —— 单独一页选倍速，行尾回显当前值
            NavigationLink {
                LongPressSpeedSettingsView()
            } label: {
                HStack {
                    Text(L("长按快进播放"))
                    Spacer()
                    Text(PlaybackPrefs.longPressMenuLabel(longPressRate))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
        } header: {
            Text(L("Library设置"))
        } footer: {
            Text(L("后台与小窗口播放只影响 Library 里的视频。"))
        }
    }

    // MARK: - Cut 功能与专属设置（V6.31：一个 Section）

    private var cutSection: some View {
        Section {
            Toggle(L("启用剪辑"), isOn: Binding(
                get: { showCut },
                set: { newValue in
                    if !newValue && !showLibrary {
                        toastMessage = L("至少要保留一个入口")
                        return
                    }
                    showCut = newValue
                }
            ))
            // Cut 专属：默认导出落点。V6.45：Library 关闭时隐藏「视频库」选项，
            // 并把选中值钳制到相册，避免 Picker 指向一个已隐藏的 tag（历史缓存也可能残留 library）。
            Picker(L("默认导出到"), selection: Binding(
                get: {
                    showLibrary ? exportDestination : IOSExportDestination.album.rawValue
                },
                set: { exportDestination = $0 }
            )) {
                Text(IOSExportDestination.album.title).tag(IOSExportDestination.album.rawValue)
                if showLibrary {
                    Text(IOSExportDestination.library.title).tag(IOSExportDestination.library.rawValue)
                }
            }
            .pickerStyle(.menu)
        } header: {
            Text(L("Cut设置"))
        } footer: {
            Text(L("关闭Library只能保存到相册"))
        }
    }

    // MARK: - 其他（对齐 LeoDrop：关于 / 支持 / 联系 / 打分 / 法务 / 版本）

    private var aboutSection: some View {
        Section {
            Button(L("关于 LeoCool")) { infoPage = .about }
            Button {
                infoPage = .support
            } label: {
                HStack {
                    Text(L("支持 LeoCool"))
                    Spacer()
                    Text(L("赞赏"))
                        .foregroundStyle(.secondary)
                }
            }
            Button(L("联系作者")) { openMail() }
            Button(L("给 App 打分")) { openReviewPage() }
            Button(L("隐私政策")) { showPrivacy = true }
            Button(L("用户协议")) { showTerms = true }
            HStack {
                Text(L("版本号"))
                Spacer()
                Text(appVersionText)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Button(L("检查更新")) { checkUpdate() }
                    .buttonStyle(.borderless)
            }
        } header: {
            Text(L("其他"))
        }
    }

    // MARK: - 辅助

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

    /// 邮件反馈：一个 mailto 就够，带上主题方便筛反馈
    private func openMail() {
        var comps = URLComponents()
        comps.scheme = "mailto"
        comps.path = IOSLegal.contactEmail
        comps.queryItems = [URLQueryItem(name: "subject", value: "LeoCool \(appVersionText)")]
        guard let url = comps.url, UIApplication.shared.canOpenURL(url) else {
            toastMessage = L("没有可用的邮件客户端，请直接发到 {1}", IOSLegal.contactEmail)
            return
        }
        UIApplication.shared.open(url, options: [:], completionHandler: nil)
    }

    /// 评分：与 LeoDrop 一致，打开 App Store 的「写评价」页；拿不到 App ID 时给提示
    private func openReviewPage() {
        Task { @MainActor in
            guard let url = await CoolInfoPage.reviewURL(), UIApplication.shared.canOpenURL(url) else {
                reviewUnavailable = true
                return
            }
            UIApplication.shared.open(url, options: [:], completionHandler: nil)
        }
    }

    private func checkUpdate() {
        toastMessage = L("当前版本 {1} 已是最新", appVersionText)
    }
}

/// 隐私政策 / 用户协议 内置文本页
struct LegalTextView: View {
    let title: String
    let bodyText: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                Text(bodyText)
                    .font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(20)
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("完成")) { dismiss() }
                }
            }
        }
    }
}


/// V6.0：界面语言选择页。英文排最上、中文排最下，点一行即时生效。
struct LanguageSettingsView: View {
    @ObservedObject private var language = IOSLanguageStore.shared

    var body: some View {
        List {
            Section {
                ForEach(IOSLanguage.selectionOrder) { option in
                    Button {
                        language.set(option)
                    } label: {
                        HStack {
                            Text(option.label)
                                .foregroundStyle(.primary)
                            Spacer()
                            if language.current == option {
                                Image(systemName: "checkmark")
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(Theme.accent)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            } footer: {
                Text(L("切换后整个 App 立即生效，语言会记在本机。"))
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.canvas)
        .navigationTitle(L("界面语言"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// V6.49：长按快进倍速选择页。8 档固定倍速，点一行即时落盘（@AppStorage），
/// 播放器长按时现读，改完不必重启播放页。
struct LongPressSpeedSettingsView: View {
    @AppStorage(PlaybackPrefs.longPressRateKey) private var longPressRate = PlaybackPrefs.defaultLongPressRate

    var body: some View {
        List {
            // V6.51：关闭档排在所有倍速之前，选中即彻底关掉长按快进
            Section {
                Button {
                    longPressRate = PlaybackPrefs.longPressDisabledValue
                } label: {
                    HStack {
                        Text(L("关闭"))
                            .foregroundStyle(.primary)
                        Spacer()
                        if abs(longPressRate - PlaybackPrefs.longPressDisabledValue) < 0.001 {
                            Image(systemName: "checkmark")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(Theme.accent)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } footer: {
                Text(L("关闭后，按住画面不会再快进。"))
            }
            Section {
                ForEach(PlaybackPrefs.longPressRates, id: \.self) { rate in
                    Button {
                        longPressRate = rate
                    } label: {
                        HStack {
                            Text(PlaybackPrefs.longPressRateLabel(rate))
                                .monospacedDigit()
                                .foregroundStyle(.primary)
                            Spacer()
                            if abs(longPressRate - rate) < 0.001 {
                                Image(systemName: "checkmark")
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(Theme.accent)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            } footer: {
                Text(L("播放时按住画面，会以这个速度快进；松手立刻回到你选的播放倍速。"))
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.canvas)
        .navigationTitle(L("长按快进播放"))
        .navigationBarTitleDisplayMode(.inline)
    }
}
