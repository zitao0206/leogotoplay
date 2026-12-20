import AppKit
import LeogotoDropKit
import SwiftUI

/// 设置。独立窗口走 ⌘,，主窗口里嵌入同一份内容。
///
/// 布局对齐 LeoCool 的设置页：整页平铺，卡片标题写在卡外，卡内每项一行、行间分隔线，
/// 右侧放操作或状态。
struct DropSettingsView: View {
    @EnvironmentObject private var state: DropAppState
    var embedded: Bool = false

    @AppStorage(DropShareRetention.defaultsKey) private var retentionRaw = DropShareRetention.never.rawValue
    @ObservedObject private var language = DropLanguageStore.drop

    @State private var showLanguage = false
    @State private var infoPage: DropInfoPage?
    @State private var reviewUnavailable = false
    @State private var showPrivacy = false
    @State private var showTerms = false
    @State private var showTransferMode = false
    @State private var cacheBytes: Int64 = 0

    @AppStorage(DropTransferMode.key) private var sendingMode: DropTransferMode = .smart

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                generalCard
                foldersCard
                settingsRowsCard
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(DropTheme.canvas)
        .onAppear {
            if postAction.rawValue != retentionRaw {
                retentionRaw = postAction.rawValue
            }
        }
        .onChange(of: retentionRaw) { _ in
            Task { await state.library.scan() }
        }
        .task {
            // 缩略图会随着浏览文件增长，设置页开着时也让它实时更新。
            while !Task.isCancelled {
                cacheBytes = DropSettingsCache.bytes
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
        .frame(minWidth: embedded ? 560 : 640, minHeight: embedded ? 460 : 560)
        .sheet(isPresented: $showLanguage) {
            DropLanguageSheet(language: language)
        }
        .sheet(item: $infoPage) { page in
            DropInfoView(page, localize: DropL)
                .tint(DropTheme.accent)
        }
        .alert(DropL("暂时无法打开评分"), isPresented: $reviewUnavailable) {
            Button(DropL("关闭"), role: .cancel) {}
        }
        .sheet(isPresented: $showPrivacy) {
            DropLegalSheet(title: DropLegalText.privacyTitle, bodyText: DropLegalText.privacy)
        }
        .sheet(isPresented: $showTerms) {
            DropLegalSheet(title: DropLegalText.termsTitle, bodyText: DropLegalText.terms)
        }
        .sheet(isPresented: $showTransferMode) {
            DropTransferModeSheet(mode: $sendingMode)
        }
    }

    // MARK: - 页头

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(DropL("设置"))
                .font(.system(size: 26, weight: .bold))
            Text(DropL("语言、目录与发送池策略"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .padding(.bottom, 2)
    }

    // MARK: - General（对齐 LeoCool：语言 + 本地缓存）

    private var generalCard: some View {
        settingsCard(DropL("通用")) {
            settingRow(DropL("界面语言")) {
                Button {
                    showLanguage = true
                } label: {
                    HStack(spacing: 8) {
                        Text(language.currentOption?.displayName ?? language.current.displayName)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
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

            settingRow(DropL("本地缓存")) {
                HStack(spacing: 10) {
                    Text(DropFormat.bytes(cacheBytes))
                        .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                    linkButton(DropL("清理")) {
                        DropSettingsCache.clear()
                        cacheBytes = 0
                    }
                }
            }
        }
    }

    /// 设置里不再暴露「发送后处理」：老版本的 3 天、7 天值在打开设置页时
    /// 归一到「不处理」，避免留下选不中的隐藏值。
    private var postAction: DropShareRetention {
        let value = DropShareRetention(rawValue: retentionRaw) ?? .never
        return value == .immediate ? .immediate : .never
    }

    // MARK: - 目录

    private var foldersCard: some View {
        settingsCard(DropL("Drop")) {
            settingRow(DropL("接收目录")) {
                HStack(spacing: 8) {
                    Text(state.folderAccess.acceptURL.path)
                        .font(.system(size: 11.5, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Button(DropL("在 Finder 中显示")) { state.revealRoot() }
                        .controlSize(.small)
                    if state.folderAccess.acceptURL != DropFolderAccess.defaultRoot() {
                        Button(DropL("恢复默认位置")) { state.folderAccess.restoreDefault() }
                            .controlSize(.small)
                    }
                    Button(DropL("更改…")) { state.folderAccess.chooseFolder() }
                        .controlSize(.small)
                }
            }
            Divider()
            settingRow(DropL("传输方式")) {
                Button {
                    showTransferMode = true
                } label: {
                    HStack(spacing: 6) {
                        Text(DropL(sendingMode.title))
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if state.folderAccess.needsAuthorization {
                Divider()
                settingRow(
                    DropL("权限"),
                    detail: state.folderAccess.lastError.map(DropL) ?? DropL("当前没有写权限。")
                ) {
                    EmptyView()
                }
            }
        }
    }

    // MARK: - 设置（对齐 LeoCool）

    private var settingsRowsCard: some View {
        settingsCard(DropL("其他")) {
            settingRow(DropL("关于 LeoDrop")) {
                linkButton(DropL("查看")) { infoPage = .about }
            }
            Divider()
            settingRow(DropL("支持开发者")) {
                linkButton(DropL("打赏")) { infoPage = .support }
            }
            Divider()
            settingRow(DropL("联系作者")) {
                linkButton(DropL("发邮件")) { openMail() }
            }
            Divider()
            settingRow(DropL("给 App 打分")) {
                linkButton("App Store") {
                    Task {
                        guard let url = await DropInfoPage.reviewURL(), NSWorkspace.shared.open(url) else {
                            reviewUnavailable = true
                            return
                        }
                    }
                }
            }
            Divider()
            settingRow(DropL("隐私政策")) {
                linkButton(DropL("查看")) { showPrivacy = true }
            }
            Divider()
            settingRow(DropL("用户协议")) {
                linkButton(DropL("查看")) { showTerms = true }
            }
            Divider()
            settingRow(DropL("版本号")) {
                HStack(spacing: 10) {
                    Text(Self.versionText)
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.primary)
                    DropUpdateButton(localize: DropL, languageCode: { DropLanguageStore.drop.currentCode })
                        .buttonStyle(.plain)
                        .foregroundStyle(DropTheme.accent)
                }
            }
        }
    }

    /// 右侧动作统一橘红：系统 .link 会跟随外观变成蓝色，与 LeoCool 不一致。
    private func linkButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).foregroundStyle(DropTheme.accent)
        }
        .buttonStyle(.plain)
        .contentShape(Rectangle())
    }

    private func openMail() {
        let subject = "LeoDrop".addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "LeoDrop"
        guard let url = URL(string: "mailto:leogotocool@qq.com?subject=\(subject)") else { return }
        NSWorkspace.shared.open(url)
    }

    private static var versionText: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "—"
        return "v\(version) (\(build))"
    }

    // MARK: - 组件

    private func boolBinding(_ keyPath: WritableKeyPath<DropSettings, Bool>) -> Binding<Bool> {
        Binding(
            get: { state.settings.value[keyPath: keyPath] },
            set: { state.settings.value[keyPath: keyPath] = $0 }
        )
    }

    /// 卡片外壳：标题在卡外，卡内一行一项。
    private func settingsCard<Content: View>(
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
            // 与 LeoCool macOS 设置页同款：系统 controlBackgroundColor 卡片、16pt 圆角、不描边
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func settingRow<Accessory: View>(
        _ title: String,
        detail: String? = nil,
        @ViewBuilder accessory: () -> Accessory
    ) -> some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 15))
                    .foregroundStyle(.primary)
                if let detail {
                    Text(detail)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            accessory()
        }
        .frame(minHeight: 28)
        .padding(.vertical, 8)
    }
}


/// 传输方式：设置页只留一行摘要，点开才是这一页。
struct DropTransferModeSheet: View {
    @Binding var mode: DropTransferMode
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                Text(DropL("传输方式"))
                    .font(.system(size: 17, weight: .semibold))
                Text(DropL("仅影响本机发送，不限制接收。"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 22)
            .padding(.top, 22)
            .padding(.bottom, 16)

            VStack(spacing: 0) {
                ForEach(DropTransferMode.allCases, id: \.self) { item in
                    Button {
                        mode = item
                    } label: {
                        HStack(spacing: 14) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(DropL(item.title))
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(.primary)
                                Text(DropL(item.hint))
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .multilineTextAlignment(.leading)
                            }
                            Spacer(minLength: 10)
                            Image(systemName: mode == item ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 15))
                                .foregroundStyle(mode == item ? DropTheme.accent : Color.secondary)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if item != DropTransferMode.allCases.last {
                        Divider().padding(.leading, 14)
                    }
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(DropTheme.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(DropTheme.hairline, lineWidth: 1)
            )
            .padding(.horizontal, 22)

            Spacer(minLength: 16)

            HStack {
                Spacer(minLength: 0)
                Button(DropL("完成")) { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 20)
        }
        .frame(width: 460, height: 372)
        .background(DropTheme.canvas)
    }
}


/// 设置页的「本地缓存」：缩略图内存缓存 + URLCache 落盘。
@MainActor
private enum DropSettingsCache {
    static var bytes: Int64 {
        Int64(DropThumbnailLoader.shared.byteCount) + Int64(URLCache.shared.currentDiskUsage)
    }

    static func clear() {
        DropThumbnailLoader.shared.clear()
        URLCache.shared.removeAllCachedResponses()
    }
}
