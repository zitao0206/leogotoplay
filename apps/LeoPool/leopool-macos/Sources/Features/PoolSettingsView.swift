import LeogotoPoolKit
import SwiftUI

/// 设置。独立窗口走 ⌘,，主窗口里嵌入同一份内容。
///
/// 这里不再分 tab：所有可调项平铺在一页，从上到下是同步、发送池、目录、高级与关于。
struct PoolSettingsView: View {
    @EnvironmentObject private var state: PoolAppState
    var embedded: Bool = false

    @AppStorage(PoolShareRetention.defaultsKey) private var retentionRaw = PoolShareRetention.never.rawValue

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                syncSection
                retentionSection
                foldersSection
                advancedSection
                aboutSection
            }
            .padding(18)
            .frame(maxWidth: 720, alignment: .leading)
        }
        .frame(minWidth: embedded ? 560 : 620, minHeight: embedded ? 460 : 540)
    }

    // MARK: - 同步

    private var syncSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            group("同步") {
                row(
                    title: "只在局域网内传输",
                    detail: "关掉后允许跨网络直连。只在完全信任的家庭网络里这么做，暴露面会变大。",
                    binding: boolBinding(\.localNetworkOnly)
                )
                row(
                    title: "后台检查待取并提醒",
                    detail: "默认关。同步是手动动作，不静默轮询；打开后每小时看一眼有没有新东西，有就发本地通知。",
                    binding: boolBinding(\.checkForPickupsInBackground)
                )
                row(
                    title: "传输开始后熄屏也继续",
                    detail: "对应 background session。大文件搬到一半锁屏不该前功尽弃。",
                    binding: boolBinding(\.continueInBackground)
                )
            }

            group("冲突与归位") {
                row(
                    title: "冲突时保留两份",
                    detail: "同名但内容不同，永不覆盖，两份都留、标冲突副本。关掉则会用较新的一份覆盖。",
                    binding: boolBinding(\.keepBothOnConflict)
                )
                row(
                    title: "同步隐藏文件与 .DS_Store",
                    detail: "一般不需要打开。",
                    binding: boolBinding(\.syncHiddenFiles)
                )
            }

            group("文字") {
                row(
                    title: "收到就自动归档",
                    detail: "默认关。开着每条消息都会多出一个 .md，一般不建议。",
                    binding: boolBinding(\.autoArchiveMessages)
                )
            }
        }
    }

    // MARK: - 发送池

    private var retentionSection: some View {
        group("发送池保留") {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("发送后的原件留多久")
                        .font(.system(size: 12))
                    Text(retention.detail)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Picker("", selection: $retentionRaw) {
                    ForEach(PoolShareRetention.allCases, id: \.rawValue) { policy in
                        Text(policy.title).tag(policy.rawValue)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: 170)
                .onChange(of: retentionRaw) { _ in
                    Task { await state.library.scan() }
                }
            }
            Text("多选、全选删除在「我的 Share」列表右上角的「选择」里；全选删除会二次确认。")
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
        }
    }

    private var retention: PoolShareRetention {
        PoolShareRetention(rawValue: retentionRaw) ?? .never
    }

    // MARK: - 目录

    private var foldersSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            group("本机共享目录") {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: "folder")
                            .foregroundStyle(PoolTheme.accent)
                        Text(state.folderAccess.rootURL.path)
                            .font(.system(size: 12, design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Button("在 Finder 中显示") { state.revealRoot() }
                            .controlSize(.small)
                        Button("更改…") { state.folderAccess.chooseFolder() }
                            .controlSize(.small)
                    }
                    Text("这里是唯一能改根目录的地方。Share 与 Accept 是强制结构：在外面删掉、改名、换成别的目录都不会被采纳，下一次扫描会按约定重建（挡路的文件会改名留证，不删除）。Accept 下每台设备的目录同样强制存在。")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                    if state.folderAccess.needsAuthorization {
                        Text(state.folderAccess.lastError ?? "当前没有写权限。")
                            .font(.system(size: 10.5))
                            .foregroundStyle(PoolTheme.warning)
                    }
                }
            }

            group("结构") {
                Text("Share 里是平铺的文件；Accept 里按发送设备分一层，目录名跟着设备备注名走。")
                    .font(.system(size: 12))
                Text("老版本 Images / Medias / Docs / Others 里的文件，启动时会自动提到根上，空目录随后删掉。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            group("文字归档") {
                Text("归档目录：Docs/")
                    .font(.system(size: 12))
                Text("手动点归档时写成 `时间戳 · 来源设备.md`，时间戳加来源天然不撞名。首行即正文，末尾附一行来源注释。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - 高级

    private var advancedSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            group("密封区") {
                Text(state.library.paths.timedDirectory.path)
                    .font(.system(size: 11.5, design: .monospaced))
                    .textSelection(.enabled)
                Text("定时投递的文件提前放这里，Finder 默认看不见。到点由 Mac 端 move 进池；关机错过则开机补做，但不补发通知。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("在 Finder 中显示") { state.revealTimedDirectory() }
                        .controlSize(.small)
                    Button("立即重新扫描") {
                        Task { await state.library.scan() }
                    }
                    .controlSize(.small)
                    Spacer()
                }
            }

            group("消息保留") {
                Text("30 天 / 500 条，超了从最旧丢。")
                    .font(.system(size: 12))
                Text("归档过的消息先落盘，不随清理消失。不做已读回执。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
            }

            group("局域网") {
                Text("服务类型 _leopool._tcp")
                    .font(.system(size: 11.5, design: .monospaced))
                Text(state.sync.isBroadcasting
                     ? "正在广播，端口 \(state.sync.listeningPort.map(String.init) ?? "—")"
                     : "没有广播")
                    .font(.system(size: 10.5))
                    .foregroundStyle(state.sync.isBroadcasting ? PoolTheme.positive : PoolTheme.warning)
                if let error = state.sync.errorMessage {
                    Text(error)
                        .font(.system(size: 10.5))
                        .foregroundStyle(PoolTheme.warning)
                }
            }
        }
    }

    // MARK: - 关于

    private var aboutSection: some View {
        group("关于") {
            HStack(spacing: 10) {
                Image(systemName: "tray.and.arrow.down.fill")
                    .font(.system(size: 18, weight: .light))
                    .foregroundStyle(PoolTheme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("LeoPool \(Self.versionText)")
                        .font(.system(size: 12, weight: .semibold))
                    Text("约定式投递，不是同步盘。写时零动作，读时点一次。")
                        .font(.system(size: 10.5))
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

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
            VStack(alignment: .leading, spacing: 10) {
                content()
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.primary.opacity(0.035))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(PoolTheme.hairline, lineWidth: 1)
            )
        }
    }

    private func row(title: String, detail: String, binding: Binding<Bool>) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12))
                Text(detail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Toggle("", isOn: binding)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
    }
}
