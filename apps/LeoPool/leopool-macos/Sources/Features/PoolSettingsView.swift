import AppKit
import LeogotoPoolKit
import SwiftUI

/// 设置。独立窗口走 ⌘,，主窗口里嵌入同一份内容。
///
/// 布局对齐 LeoCool 的设置页：整页平铺，卡片标题写在卡外，卡内每项一行、行间分隔线，
/// 右侧放操作或状态。
struct PoolSettingsView: View {
    @EnvironmentObject private var state: PoolAppState
    var embedded: Bool = false

    @AppStorage(PoolShareRetention.defaultsKey) private var retentionRaw = PoolShareRetention.never.rawValue
    @ObservedObject private var language = PoolLanguageStore.shared

    @State private var showLanguage = false
    @State private var showPrivacy = false
    @State private var showTerms = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                foldersCard
                retentionCard
                settingsRowsCard
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(PoolTheme.canvas)
        .frame(minWidth: embedded ? 560 : 640, minHeight: embedded ? 460 : 560)
        .sheet(isPresented: $showLanguage) {
            PoolLanguageSheet(language: language)
        }
        .sheet(isPresented: $showPrivacy) {
            PoolLegalSheet(title: PoolLegalText.privacyTitle, bodyText: PoolLegalText.privacy)
        }
        .sheet(isPresented: $showTerms) {
            PoolLegalSheet(title: PoolLegalText.termsTitle, bodyText: PoolLegalText.terms)
        }
    }

    // MARK: - 页头

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(PoolL("设置"))
                .font(.system(size: 26, weight: .bold))
            Text(PoolL("同步、目录与发送池策略"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .padding(.bottom, 2)
    }

    // MARK: - 发送池

    private var retentionCard: some View {
        settingsCard(PoolL("发送池保留")) {
            settingRow(
                PoolL("发送后的原件留多久"),
                detail: PoolL(retention.detail)
            ) {
                Picker("", selection: $retentionRaw) {
                    ForEach(PoolShareRetention.allCases, id: \.rawValue) { policy in
                        Text(PoolL(policy.title)).tag(policy.rawValue)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: 180)
                .onChange(of: retentionRaw) { _ in
                    Task { await state.library.scan() }
                }
            }
        }
    }

    private var retention: PoolShareRetention {
        PoolShareRetention(rawValue: retentionRaw) ?? .never
    }

    // MARK: - 目录

    private var foldersCard: some View {
        settingsCard(PoolL("目录设置")) {
            settingRow(PoolL("根目录")) {
                HStack(spacing: 8) {
                    Text(state.folderAccess.rootURL.path)
                        .font(.system(size: 11.5, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Button(PoolL("在 Finder 中显示")) { state.revealRoot() }
                        .controlSize(.small)
                    Button(PoolL("更改…")) { state.folderAccess.chooseFolder() }
                        .controlSize(.small)
                }
            }
            if state.folderAccess.needsAuthorization {
                Divider()
                settingRow(
                    PoolL("权限"),
                    detail: state.folderAccess.lastError.map(PoolL) ?? PoolL("当前没有写权限。")
                ) {
                    EmptyView()
                }
            }
            Divider()
            settingRow(
                PoolL("Share 与 Accept 自动生成"),
                detail: PoolL("只设置根目录；Share 和 Accept 由 App 建在根下，在外面被删、改名、换成别处都不采纳，下次扫描按约定重建；挡路的文件改名留证，不删除。Accept 下每台设备的目录同样强制存在。")
            ) {
                EmptyView()
            }
            Divider()
            settingRow(
                PoolL("Share 与 Accept"),
                detail: PoolL("Share 平铺文件；Accept 按发送设备分一层，目录名跟着设备备注名走。老版本 Images / Medias / Docs / Others 里的文件启动时自动提到根上。")
            ) {
                EmptyView()
            }
        }
    }

    // MARK: - 设置（对齐 LeoCool）

    private var settingsRowsCard: some View {
        settingsCard(PoolL("设置")) {
            settingRow(PoolL("界面语言")) {
                Button {
                    showLanguage = true
                } label: {
                    HStack(spacing: 8) {
                        Text(language.current.label)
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
                            .fill(PoolTheme.surfaceElevated)
                    )
                }
                .buttonStyle(.plain)
            }

            Divider()

            settingRow(PoolL("隐私政策")) {
                linkButton(PoolL("查看")) { showPrivacy = true }
            }

            Divider()

            settingRow(PoolL("用户协议")) {
                linkButton(PoolL("查看")) { showTerms = true }
            }

            Divider()

            settingRow(PoolL("联系作者")) {
                linkButton(PoolL("发邮件")) { openMail() }
            }

            Divider()

            settingRow(PoolL("版本号")) {
                Text(Self.versionText)
                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Divider()

            settingRow(PoolL("关于")) {
                Text(PoolL("局域网约定式投递 · macOS"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func linkButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.link)
            .font(.system(size: 12))
    }

    private func openMail() {
        let subject = "LeoPool".addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "LeoPool"
        guard let url = URL(string: "mailto:leogotocool@qq.com?subject=\(subject)") else { return }
        NSWorkspace.shared.open(url)
    }

    private static var versionText: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "—"
        return "v\(version) (\(build))"
    }

    // MARK: - 组件

    private func boolBinding(_ keyPath: WritableKeyPath<PoolSettings, Bool>) -> Binding<Bool> {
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
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(PoolTheme.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(PoolTheme.hairline, lineWidth: 1)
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
                    .font(.system(size: 14))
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
