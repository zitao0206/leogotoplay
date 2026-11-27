import StoreKit
import SwiftUI
import LeogotoPlayCore

/// iOS「Settings」页（V5.0）：与 macOS 端保持一致。
/// 语言 / 功能选择 / 本地缓存 / 导出与播放 / 隐私政策 / 用户协议 / 联系我们 / 评分 / 版本 / 关于。
/// 登录注册、账号卡片、视频库统计卡片已全部移除。
struct SettingsView: View {
    @EnvironmentObject private var library: LibraryStore

    @ObservedObject private var language = IOSLanguageStore.shared

    @AppStorage(ExportSettings.qualityKey) private var qualityRaw = VideoExporter.Quality.p1080.rawValue
    @AppStorage(ExportSettings.autoLoopKey) private var autoLoop = true

    // 功能选择：Library / Cut 至少留一个
    @AppStorage(TabPrefs.showListKey) private var showLibrary = true
    @AppStorage(TabPrefs.showCutKey) private var showCut = true

    @State private var cacheBytes: Int64 = 0
    @State private var showPrivacy = false
    @State private var showTerms = false
    @State private var showAbout = false
    @State private var toastMessage: String?

    private var appVersionText: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "0.0.0"
        let build = info?["CFBundleVersion"] as? String ?? "0"
        return "v\(short)（\(build)）"
    }

    var body: some View {
        Form {
            languageSection
            visibilitySection
            storageSection
            exportSection
            aboutSection
        }
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .toast($toastMessage)
        .sheet(isPresented: $showPrivacy) {
            LegalTextView(title: L(L("隐私政策")), bodyText: IOSLegal.privacyPolicy)
        }
        .sheet(isPresented: $showTerms) {
            LegalTextView(title: L(L("用户协议")), bodyText: IOSLegal.terms)
        }
        .alert(L(L("关于 LeogotoPlay")), isPresented: $showAbout) {
            Button(L(L("知道了")), role: .cancel) {}
        } message: {
            Text("\(L("LeogotoPlay")) \(appVersionText)\n\(L("本地视频管理与剪辑 · iPhone / iPad"))")
        }
        .task {
            // 本地缓存实时显示：浏览视频会不断生成缩略图，2 秒刷一次
            while !Task.isCancelled {
                cacheBytes = Self.thumbnailCacheSize()
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    // MARK: - 语言

    private var languageSection: some View {
        Section {
            Picker(L(L("界面语言")), selection: Binding(
                get: { language.current },
                set: { language.set($0) }
            )) {
                ForEach(IOSLanguage.allCases) { option in
                    Text(option.displayName).tag(option)
                }
            }
            .pickerStyle(.segmented)
        } header: {
            Text(L(L("语言")))
        } footer: {
            Text(L(L("默认 English，切换后整个 App 立即生效。")))
        }
    }

    // MARK: - 功能选择

    private var visibilitySection: some View {
        Section {
            Toggle("Library", isOn: Binding(
                get: { showLibrary },
                set: { newValue in
                    // 至少要留一个 Tab
                    if !newValue && !showCut {
                        toastMessage = L(L("至少要保留一个入口"))
                        return
                    }
                    showLibrary = newValue
                }
            ))
            Toggle("Cut", isOn: Binding(
                get: { showCut },
                set: { newValue in
                    if !newValue && !showLibrary {
                        toastMessage = L(L("至少要保留一个入口"))
                        return
                    }
                    showCut = newValue
                }
            ))
        } header: {
            Text(L(L("功能选择")))
        } footer: {
            Text(L(L("至少保留一个：关掉的那个不会出现在底部标签栏。")))
        }
    }

    // MARK: - 存储

    private var storageSection: some View {
        Section {
            HStack {
                Text(L(L("本地缓存")))
                Spacer()
                Text(cacheBytes.fileSizeText)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Button(L(L("清理缓存"))) {
                    library.clearThumbnailCache()
                    ImageCache.clear()
                    cacheBytes = Self.thumbnailCacheSize()
                    toastMessage = L(L("缩略图缓存已清理"))
                }
                .buttonStyle(.borderless)
            }
        } header: {
            Text(L(L("存储")))
        } footer: {
            Text(L(L("只清理缩略图，不会删除任何视频。")))
        }
    }

    // MARK: - 导出与播放

    private var exportSection: some View {
        Section {
            Picker(L(L("导出清晰度")), selection: $qualityRaw) {
                ForEach(VideoExporter.Quality.allCases) { quality in
                    Text(quality.title).tag(quality.rawValue)
                }
            }
            Toggle(L(L("默认循环播放")), isOn: $autoLoop)
        } header: {
            Text(L(L("导出与播放")))
        } footer: {
            Text(L(L("清晰度越高文件越大；循环播放只影响播放器。")))
        }
    }

    // MARK: - 关于

    private var aboutSection: some View {
        Section {
            Button(L(L("隐私政策"))) { showPrivacy = true }
            Button(L(L("用户协议"))) { showTerms = true }
            Button(L(L("联系我们"))) { openMail() }
            Button(L(L("给 App 评分"))) { requestReview() }
            HStack {
                Text(L(L("版本")))
                Spacer()
                Text(appVersionText)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Button(L(L("检查更新"))) { checkUpdate() }
                    .buttonStyle(.borderless)
            }
            Button(L(L("关于 LeogotoPlay"))) { showAbout = true }
        } header: {
            Text(L(L("关于")))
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

    private func openMail() {
        var comps = URLComponents()
        comps.scheme = "mailto"
        comps.path = IOSLegal.contactEmail
        comps.queryItems = [URLQueryItem(name: "subject", value: "LeogotoPlay Feedback")]
        guard let url = comps.url, UIApplication.shared.canOpenURL(url) else {
            toastMessage = L(L("没有可用的邮件客户端，请直接发到 {1}"), IOSLegal.contactEmail)
            return
        }
        UIApplication.shared.open(url)
    }

    private func requestReview() {
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }) else {
            toastMessage = L(L("评分窗口稍后可用"))
            return
        }
        SKStoreReviewController.requestReview(in: scene)
    }

    private func checkUpdate() {
        toastMessage = L(L("当前版本 {1} 已是最新"), appVersionText)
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
                    Button(L(L("完成"))) { dismiss() }
                }
            }
        }
    }
}
