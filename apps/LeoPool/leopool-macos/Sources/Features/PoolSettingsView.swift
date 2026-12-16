import LeogotoPoolKit
import SwiftUI

/// 设置。独立窗口走 ⌘,，主窗口里嵌入同一份内容。
///
/// 布局对齐 LeoCool 的设置页：整页平铺，卡片标题写在卡外，卡内每项一行、行间分隔线，
/// 开关统一贴右。不再分 tab。
struct PoolSettingsView: View {
    @EnvironmentObject private var state: PoolAppState
    var embedded: Bool = false

    @AppStorage(PoolShareRetention.defaultsKey) private var retentionRaw = PoolShareRetention.never.rawValue

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                syncCard
                conflictCard
                textCard
                retentionCard
                foldersCard
                advancedCard
                aboutCard
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .frame(minWidth: embedded ? 560 : 640, minHeight: embedded ? 460 : 560)
    }

    // MARK: - 同步

    private var syncCard: some View {
        settingsCard("同步") {
            settingRow(
                "只在局域网内传输",
                detail: "关掉后允许跨网络直连。只在完全信任的家庭网络里这么做，暴露面会变大。"
            ) {
                Toggle("", isOn: boolBinding(\.localNetworkOnly))
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
            Divider()
            settingRow(
                "后台检查待取并提醒",
                detail: "默认关。同步是手动动作，不静默轮询；打开后每小时看一眼，有新东西就发本地通知。"
            ) {
                Toggle("", isOn: boolBinding(\.checkForPickupsInBackground))
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
            Divider()
            settingRow(
                "传输开始后熄屏也继续",
                detail: "对应 background session。大文件搬到一半锁屏不该前功尽弃。"
            ) {
                Toggle("", isOn: boolBinding(\.continueInBackground))
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
        }
    }

    // MARK: - 冲突

    private var conflictCard: some View {
        settingsCard("冲突与归位") {
            settingRow(
                "冲突时保留两份",
                detail: "同名但内容不同，永不覆盖，两份都留、标冲突副本。关掉则会用较新的一份覆盖。"
            ) {
                Toggle("", isOn: boolBinding(\.keepBothOnConflict))
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
            Divider()
            settingRow("同步隐藏文件与 .DS_Store", detail: "一般不需要打开。") {
                Toggle("", isOn: boolBinding(\.syncHiddenFiles))
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
        }
    }

    // MARK: - 文字

    private var textCard: some View {
        settingsCard("文字") {
            settingRow(
                "收到就自动归档",
                detail: "默认关。开着每条消息都会多出一个 .md，一般不建议。"
            ) {
                Toggle("", isOn: boolBinding(\.autoArchiveMessages))
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
        }
    }

    // MARK: - 发送池

    private var retentionCard: some View {
        settingsCard("发送池保留") {
            settingRow(
                "发送后的原件留多久",
                detail: retention.detail
            ) {
                Picker("", selection: $retentionRaw) {
                    ForEach(PoolShareRetention.allCases, id: \.rawValue) { policy in
                        Text(policy.title).tag(policy.rawValue)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: 180)
                .onChange(of: retentionRaw) { _ in
                    Task { await state.library.scan() }
                }
            }
            Divider()
            settingRow("多选与删除", detail: "池子列表右上角「选择」进入勾选；删除前都会二次确认。") {
                EmptyView()
            }
        }
    }

    private var retention: PoolShareRetention {
        PoolShareRetention(rawValue: retentionRaw) ?? .never
    }

    // MARK: - 目录

    private var foldersCard: some View {
        settingsCard("本机共享目录") {
            settingRow("目录位置") {
                HStack(spacing: 8) {
                    Text(state.folderAccess.rootURL.path)
                        .font(.system(size: 11.5, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Button("在 Finder 中显示") { state.revealRoot() }
                        .controlSize(.small)
                    Button("更改…") { state.folderAccess.chooseFolder() }
                        .controlSize(.small)
                }
            }
            if state.folderAccess.needsAuthorization {
                Divider()
                settingRow("权限", detail: state.folderAccess.lastError ?? "当前没有写权限。") {
                    EmptyView()
                }
            }
            Divider()
            settingRow(
                "结构是强制的",
                detail: "Share 与 Accept 在外面被删、改名、换成别处都不会被采纳，下次扫描按约定重建；挡路的文件改名留证，不删除。Accept 下每台设备的目录同样强制存在。根目录只能在这里改。"
            ) {
                EmptyView()
            }
            Divider()
            settingRow(
                "Share 与 Accept",
                detail: "Share 平铺文件；Accept 按发送设备分一层，目录名跟着设备备注名走。老版本 Images / Medias / Docs / Others 里的文件启动时自动提到根上。"
            ) {
                EmptyView()
            }
        }
    }

    // MARK: - 高级

    private var advancedCard: some View {
        settingsCard("高级") {
            settingRow("密封区") {
                HStack(spacing: 8) {
                    Text(state.library.paths.timedDirectory.path)
                        .font(.system(size: 11, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Button("在 Finder 中显示") { state.revealTimedDirectory() }
                        .controlSize(.small)
                    Button("重新扫描") { Task { await state.library.scan() } }
                        .controlSize(.small)
                }
            }
            Divider()
            settingRow(
                "定时投递",
                detail: "文件提前放密封区，Finder 默认看不见；到点由 Mac 端移进池，关机错过则开机补做，不补发通知。"
            ) {
                EmptyView()
            }
            Divider()
            settingRow("消息保留", detail: "30 天 / 500 条，超了从最旧丢；归档过的先落盘，不随清理消失。") {
                EmptyView()
            }
            Divider()
            settingRow("局域网服务") {
                HStack(spacing: 8) {
                    Text("_leopool._tcp")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Text(state.sync.isBroadcasting
                         ? "广播中 · \(state.sync.listeningPort.map(String.init) ?? "—")"
                         : "未广播")
                        .font(.system(size: 11))
                        .foregroundStyle(state.sync.isBroadcasting ? PoolTheme.positive : PoolTheme.warning)
                }
            }
            if let error = state.sync.errorMessage {
                Divider()
                settingRow("广播异常", detail: error) { EmptyView() }
            }
        }
    }

    // MARK: - 关于

    private var aboutCard: some View {
        settingsCard("关于") {
            settingRow("LeoPool") {
                HStack(spacing: 8) {
                    Text(Self.versionText)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Text("约定式投递，不是同步盘")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
            }
        }
    }

    private static var versionText: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "—"
        return "\(version) (\(build))"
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
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.primary.opacity(0.045))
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
                    .font(.system(size: 13))
                if let detail {
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            accessory()
        }
        .frame(minHeight: 26)
        .padding(.vertical, 7)
    }
}
