import StoreKit
import SwiftUI
import LeogotoPlayCore

/// iOS「Settings」页（V5.0）：与 macOS 端保持一致。
/// 语言 / 功能选择 / 本地缓存 / 导出与播放 / 隐私政策 / 用户协议 / 评分 / 版本 / 关于。
/// 登录注册、账号卡片、视频库统计卡片已全部移除。
struct SettingsView: View {
    @EnvironmentObject private var library: LibraryStore

    @ObservedObject private var language = IOSLanguageStore.shared

    // V6.3：LeoCool Pro 订阅状态（Me 页最上方卡片 + Tab 红点都读它）
    @ObservedObject private var subscription = SubscriptionStore.shared

    // 功能选择：Library / Cut 至少留一个
    @AppStorage(TabPrefs.showListKey) private var showLibrary = true
    @AppStorage(TabPrefs.showCutKey) private var showCut = true

    // V6.31：Library 专属设置（播放与后台），与播放器共用同一组 key
    @AppStorage(PlaybackPrefs.backgroundPlayKey) private var backgroundPlay = false
    @AppStorage(PlaybackPrefs.pictureInPictureKey) private var pictureInPicture = false
    // V6.31：Cut 专属设置 —— 剪辑默认导出落点
    @AppStorage(PlaybackPrefs.exportDestinationKey) private var exportDestination = IOSExportDestination.album.rawValue

    @State private var cacheBytes: Int64 = 0
    @State private var showPrivacy = false
    @State private var showTerms = false
    @State private var showAbout = false
    @State private var toastMessage: String?

    /// V6.8：只显示语义版本（v1.0 / v1.0.1），不再把内部构建号拼在后面
    private var appVersionText: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "0.0.0"
        return "v\(short)"
    }

    var body: some View {
        Form {
            subscriptionSection
            languageSection
            librarySection
            cutSection
            storageSection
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
        .alert(L("关于"), isPresented: $showAbout) {
            Button(L("知道了"), role: .cancel) {}
        } message: {
            Text("\(L("LeoCool")) \(appVersionText)\n\(L("本地视频管理与剪辑 · iPhone / iPad"))")
        }
        .task {
            await subscription.start()
        }
        .onChange(of: subscription.message) { value in
            if let value { toastMessage = L(value); subscription.message = nil }
        }
        .task {
            // 本地缓存实时显示：浏览视频会不断生成缩略图，2 秒刷一次
            while !Task.isCancelled {
                cacheBytes = Self.thumbnailCacheSize()
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    // MARK: - 订阅（V6.3：Me 页最上方）

    private var subscriptionSection: some View {
        Section {
            SubscriptionCardView(
                store: subscription,
                onTerms: { showTerms = true },
                onPrivacy: { showPrivacy = true }
            )
            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
            .listRowBackground(Color.clear)
        }
    }

    // MARK: - 语言

    private var languageSection: some View {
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
        } header: {
            Text(L("语言"))
        } footer: {
            Text(L("默认 English，切换后整个 App 立即生效。"))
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
            Toggle(L("后台播放"), isOn: $backgroundPlay)
            Toggle(L("画中画-小窗口播放"), isOn: $pictureInPicture)
        } header: {
            Text("Library")
        } footer: {
            Text(L("至少保留一个：关掉的那个不会出现在底部标签栏。后台播放与画中画只影响 Library 里的视频。"))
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
            // Cut 专属：默认导出落点（相册 / 视频库）
            Picker(L("默认导出到"), selection: $exportDestination) {
                Text(IOSExportDestination.album.title).tag(IOSExportDestination.album.rawValue)
                Text(IOSExportDestination.library.title).tag(IOSExportDestination.library.rawValue)
            }
            .pickerStyle(.menu)
        } header: {
            Text("Cut")
        } footer: {
            Text(L("剪辑导出时「保存位置」默认用这里选的落点，导出面板里仍可临时改。关闭 Library 时只能存相册。"))
        }
    }

    // MARK: - 存储

    private var storageSection: some View {
        Section {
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
            Text(L("存储"))
        } footer: {
            Text(L("只清理缩略图，不会删除任何视频。"))
        }
    }

    // MARK: - 关于

    private var aboutSection: some View {
        Section {
            Button(L("隐私政策")) { showPrivacy = true }
            Button(L("用户协议")) { showTerms = true }
            Button(L("给 App 评分")) { requestReview() }
            HStack {
                Text(L("版本"))
                Spacer()
                Text(appVersionText)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Button(L("检查更新")) { checkUpdate() }
                    .buttonStyle(.borderless)
            }
            Button(L("关于")) { showAbout = true }
        } header: {
            Text(L("支持"))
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

    private func requestReview() {
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }) else {
            toastMessage = L("评分窗口稍后可用")
            return
        }
        SKStoreReviewController.requestReview(in: scene)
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

    // V6.3：LeoCool Pro 订阅状态（Me 页最上方卡片 + Tab 红点都读它）
    @ObservedObject private var subscription = SubscriptionStore.shared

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
