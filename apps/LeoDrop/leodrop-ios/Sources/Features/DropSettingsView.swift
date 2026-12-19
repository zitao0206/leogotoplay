import SwiftUI
import UIKit
import LeogotoDropKit

struct DropSettingsView: View {
    @EnvironmentObject private var model: DropAppModel

    @State private var sheet: SettingsSheet?
    @State private var showSupport = false
    @State private var showContact = false
    @State private var cacheBytes = 0

    /// 联系作者的邮箱；只在这里出现一次，弹框和复制都用它
    static let supportEmail = "leogotocool@qq.com"

    private enum SettingsSheet: Identifiable {
        case language
        case legal(SupportDocument)
        case about

        var id: String {
            switch self {
            case .language: return "language"
            case .legal(let doc): return "legal-\(doc.rawValue)"
            case .about: return "about"
            }
        }
    }

    fileprivate enum SupportDocument: String, Identifiable {
        case privacy
        case terms

        var id: String { rawValue }

        var title: String {
            switch self {
            case .privacy: return "隐私政策"
            case .terms: return "用户协议"
            }
        }

        var paragraphs: [String] {
            switch self {
            case .privacy:
                return [
                    DropL("LeoDrop 的文件传输只在你确认配对的设备之间、通过局域网或点对点 Wi-Fi 进行。文件保存在设备本机，不经过 LeoDrop 服务器。"),
                    DropL("为了发现附近设备，App 会使用本地网络权限，并读取当前网络中的设备名称与地址。我们不会上传文件内容、文件名或设备标识。"),
                    DropL("你可以随时在「设备」中解除配对，解除后不会继续建立连接。")
                ]
            case .terms:
                return [
                    DropL("LeoDrop 按现状提供，用于在可信局域网内传输你自己的文件。"),
                    DropL("请勿发送违法、侵权或恶意内容；因设备丢失、网络配置或误删造成的文件损失，需由你自行承担。"),
                    DropL("使用即表示你同意遵守当地法律和 App Store 的相关条款。")
                ]
            }
        }
    }

    var body: some View {
        ZStack {
            Color.dropBg.ignoresSafeArea()

            VStack(spacing: 0) {

                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        generalGroup
                        DropSendingModes()
                        supportGroup
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 16)
                    .padding(.bottom, 28)
                }
                .scrollIndicators(.hidden)
            }
        }
        .onAppear {
            if model.shareRetention != .immediate && model.shareRetention != .never {
                model.shareRetention = .never
            }
            refreshCache()
        }
        .onReceive(Timer.publish(every: 5, on: .main, in: .common).autoconnect()) { _ in
            refreshCache()
        }
        .task {
            let args = ProcessInfo.processInfo.arguments
            guard let index = args.firstIndex(of: "-openSettingsSheet"),
                  index + 1 < args.count else { return }
            try? await Task.sleep(nanoseconds: 500_000_000)
            switch args[index + 1] {
            case "language": sheet = .language
            case "privacy": sheet = .legal(.privacy)
            case "terms": sheet = .legal(.terms)
            case "about": sheet = .about
            case "support": showSupport = true
            default: break
            }
        }
        .navigationDestination(isPresented: $showSupport) {
            DropInfoView(.support, localize: DropL)
                .dropBackButton()
                .tint(DropTheme.accent)
                .background(Color.dropBg.ignoresSafeArea())
                .navigationTitle(DropL("支持开发者"))
                .navigationBarTitleDisplayMode(.inline)
        }
        .alert(DropL("联系作者"), isPresented: $showContact) {
            Button(DropL("取消"), role: .cancel) {}
            Button(DropL("复制")) {
                UIPasteboard.general.string = Self.supportEmail
                model.toast = DropL("已复制")
            }
        } message: {
            Text(Self.supportEmail)
        }
        .sheet(item: $sheet) { item in
            settingsSheet(item)
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(22)
                .presentationBackground(Color.dropSheet)
        }
    }

    // MARK: - General

    private var generalGroup: some View {
        DropSettingsGroup(label: DropL("通用")) {
            DropSettingRow(title: DropL("界面语言"), action: { sheet = .language }) {
                HStack(spacing: 6) {
                    Text(DropLocalization.displayName)
                        .font(.system(size: 13.5))
                        .foregroundStyle(Color.dropInk3)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.dropInk3)
                }
            }

            DropSettingRow(showsDivider: false) {
                HStack(spacing: 10) {
                    Text(DropL("本地缓存"))
                        .font(.system(size: 14.5))
                        .foregroundStyle(Color.dropInk)
                    Spacer(minLength: 0)
                    Text(cacheText)
                        .font(.system(size: 13.5).monospacedDigit())
                        .foregroundStyle(Color.dropInk3)
                    Button(DropL("清除")) {
                        clearCache()
                    }
                    .font(.system(size: 14))
                    .foregroundStyle(Color.dropAccent)
                    .buttonStyle(.plain)
                }
                .frame(minHeight: 54)
            }
        }
    }

    // MARK: - Support

    private var supportGroup: some View {
        DropSettingsGroup(label: DropL("其他")) {
            supportLink(DropL("关于 LeoDrop")) { sheet = .about }
            supportLink(DropL("支持开发者"), detail: DropL("打赏")) { showSupport = true }
            supportLink(DropL("联系作者")) { showContact = true }
            supportLink(DropL("给 App 打分")) { rateApp() }
            supportLink(DropL("隐私政策")) { sheet = .legal(.privacy) }
            supportLink(DropL("用户协议")) { sheet = .legal(.terms) }
            DropSettingRow(title: DropL("版本号"), showsDivider: false) {
                HStack(spacing: 10) {
                    Text(versionText).font(.subheadline.monospacedDigit()).foregroundStyle(Color.dropInk3)
                        .fixedSize()
                    DropUpdateButton(localize: DropL)
                        .font(.subheadline)
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.dropAccent)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func supportLink(
        _ title: String,
        detail: String? = nil,
        action: @escaping () -> Void
    ) -> some View {
        DropSettingRow(title: title, titleColor: .dropAccent, action: action) {
            HStack(spacing: 6) {
                if let detail {
                    Text(detail).font(.system(size: 13.5))
                        .foregroundStyle(Color.dropInk2)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .accessibilityHidden(true)
            }
            .foregroundStyle(Color.dropInk3)
        }
    }

    // MARK: - 本地缓存

    private var cacheText: String {
        if cacheBytes < 1024 { return "0 KB" }
        return DropByteCountText(Int64(cacheBytes))
    }

    private func refreshCache() {
        cacheBytes = DropThumbnailLoader.shared.byteCount
    }

    private func clearCache() {
        let old = cacheText
        guard cacheBytes >= 1024 else {
            model.toast = "缓存已经是空的"
            refreshCache()
            return
        }
        DropThumbnailLoader.shared.clear()
        URLCache.shared.removeAllCachedResponses()
        refreshCache()
        model.toast = String(format: DropL("已清除 %@ 本地缓存"), old)
    }

    // MARK: - 版本

    private var versionText: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "v\(short) (\(build))"
    }

    private func rateApp() {
        Task {
            guard let url = await DropInfoPage.reviewURL(), await UIApplication.shared.open(url) else {
                model.toast = DropL("暂时无法打开评分")
                return
            }
        }
    }

    // MARK: - Sheet 内容

    @ViewBuilder
    private func settingsSheet(_ item: SettingsSheet) -> some View {
        switch item {
        case .language:
            InterfaceLanguageListChoiceSheet(
                store: DropLocalization.store,
                style: .init(
                    background: Color.dropSheet,
                    rowBackground: Color.dropSheetRow,
                    primaryText: Color.dropInk,
                    secondaryText: Color.dropInk3,
                    accent: Color.dropGreen,
                    title: DropL("语言"),
                    subtitle: DropL("切换后立即生效。"),
                    currentTitle: DropL("当前"),
                    cancelTitle: DropL("取消")
                ),
                searchPlaceholder: DropL("搜索语言"),
                systemTitle: DropL("跟随系统")
            ) { code in
                model.appLanguageCode = code
                sheet = nil
                let name = code == InterfaceLanguageOption.systemCode
                    ? DropL("跟随系统")
                    : (InterfaceLanguageCatalog.option(for: code)?.displayName ?? code)
                model.toast = DropL("界面语言") + " · " + name
            }
            .presentationDetents([.large])

        case .legal(let doc):
            DropLegalSheet(document: doc)
                .presentationDetents([.fraction(0.48)])

        case .about:
            DropInfoView(.about, localize: DropL)
                .presentationDetents([.large])
        }
    }
}

// MARK: - 设置卡片

private struct DropSettingsGroup<Content: View>: View {
    let label: String
    let content: Content

    init(label: String, @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(DropL(label))
                .font(.system(size: 13, weight: .semibold))
                .tracking(0.2)
                .foregroundStyle(Color.dropLabel)
                .padding(.horizontal, 6)

            VStack(spacing: 0) { content }
                .background(Color.dropCard2)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(Color.dropLine, lineWidth: 0.5)
                )
        }
    }
}

private struct DropSettingRow<Content: View>: View {
    var action: (() -> Void)? = nil
    var showsDivider = true
    private let content: AnyView

    init(
        title: String,
        titleColor: Color = .dropInk,
        action: (() -> Void)? = nil,
        showsDivider: Bool = true,
        @ViewBuilder trailing: () -> Content
    ) {
        self.action = action
        self.showsDivider = showsDivider
        self.content = AnyView(
            HStack(spacing: 0) {
                Text(DropL(title))
                    .font(.system(size: 14.5))
                    .foregroundStyle(titleColor)
                Spacer(minLength: 12)
                trailing()
            }
            .frame(minHeight: 54)
        )
    }

    init(
        action: (() -> Void)? = nil,
        showsDivider: Bool = true,
        @ViewBuilder content: () -> Content
    ) {
        self.action = action
        self.showsDivider = showsDivider
        self.content = AnyView(content())
    }

    var body: some View {
        Group {
            if let action {
                Button(action: action) { rowContent }
                    .buttonStyle(.plain)
            } else {
                rowContent
            }
        }
    }

    private var rowContent: some View {
        content
            .padding(.horizontal, 16)
            .contentShape(Rectangle())
            .overlay(alignment: .bottom) {
                if showsDivider {
                    Rectangle()
                        .fill(Color.dropLine)
                        .frame(height: 0.5)
                }
            }
    }
}

// MARK: - 选择面板

private struct DropChoiceSheet: View {
    struct Option: Identifiable {
        let title: String
        let detail: String?
        var id: String { title }
    }

    let title: String
    let subtitle: String
    let options: [Option]
    let selected: String
    let onSelect: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            DropSheetHeader(title: title, subtitle: subtitle)

            DropActionCard {
                ForEach(Array(options.enumerated()), id: \.element.id) { index, option in
                    Button {
                        onSelect(option.title)
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(DropL(option.title))
                                    .font(.system(size: 14))
                                    .foregroundStyle(Color.dropInk)
                                if let detail = option.detail {
                                    Text(DropL(detail))
                                        .font(.system(size: 11))
                                        .foregroundStyle(Color.dropInk3)
                                        .multilineTextAlignment(.leading)
                                }
                            }
                            Spacer(minLength: 0)
                            if selected == option.title {
                                HStack(spacing: 3) {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 8, weight: .bold))
                                    Text(DropL("当前"))
                                        .font(.system(size: 10, weight: .semibold))
                                }
                                .foregroundStyle(Color.dropGreen)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Color.dropGreen.opacity(0.10))
                                .clipShape(Capsule())
                            }
                        }
                        .padding(.horizontal, 14)
                        .frame(minHeight: 50)
                        .contentShape(Rectangle())
                        .overlay(alignment: .bottom) {
                            if index < options.count - 1 {
                                Rectangle()
                                    .fill(Color.white.opacity(0.06))
                                    .frame(height: 0.5)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }

            DropSheetActions {
                DropSheetButton(title: "取消", style: .soft) { dismiss() }
            }

            Spacer(minLength: 0)
        }
    }
}

// MARK: - 法务与关于

private struct DropLegalSheet: View {
    let document: DropSettingsView.SupportDocument
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            DropSheetHeader(
                title: document.title,
                subtitle: "最后更新：2026-12-17"
            )

            ScrollView {
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(Array(document.paragraphs.enumerated()), id: \.offset) { _, paragraph in
                        Text(paragraph)
                            .font(.system(size: 12))
                            .foregroundStyle(Color.dropInk2)
                            .lineSpacing(5)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 10)
            }
            .scrollIndicators(.hidden)

            DropSheetActions {
                DropSheetButton(title: "关闭", style: .soft) { dismiss() }
            }

            Spacer(minLength: 0)
        }
    }
}

struct DropSendingModes: View {
    @AppStorage(DropTransferMode.key) private var sendingMode: DropTransferMode = .smart

    var body: some View {
        DropSettingsGroup(label: DropL("传输方式")) {
            ForEach(DropTransferMode.allCases, id: \.self) { mode in
                Button {
                    sendingMode = mode
                } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(DropL(mode.title)).font(.body)
                            Text(DropL(mode.hint))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .multilineTextAlignment(.leading)
                        Spacer(minLength: 4)
                        Image(systemName: sendingMode == mode ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(sendingMode == mode ? Color.dropAccent : Color.secondary)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(sendingMode == mode ? .isSelected : [])
                Divider()
            }
            Text(DropL("仅影响本机发送，不限制接收。"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
        }
    }
}
