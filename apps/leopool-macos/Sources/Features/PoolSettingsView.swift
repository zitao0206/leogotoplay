import LeogotoPoolKit
import SwiftUI

/// 设置。独立窗口走 ⌘,，主窗口里嵌入同一份内容。
struct PoolSettingsView: View {
    @EnvironmentObject private var state: PoolAppState
    var embedded: Bool = false

    var body: some View {
        TabView {
            general.tabItem { Label("通用", systemImage: "slider.horizontal.3") }
            folders.tabItem { Label("文件夹", systemImage: "folder") }
            devices.tabItem { Label("设备", systemImage: "laptopcomputer") }
            advanced.tabItem { Label("高级", systemImage: "wrench.and.screwdriver") }
            about.tabItem { Label("关于", systemImage: "info.circle") }
        }
        .padding(embedded ? 0 : 14)
        .frame(minWidth: embedded ? 560 : 620, minHeight: embedded ? 460 : 540)
    }

    // MARK: - 通用

    private var general: some View {
        ScrollView {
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
                        title: "拖进来按类型自动归位",
                        detail: "按后缀进 Images / Medias / Docs / Others，省一次整理。",
                        binding: boolBinding(\.autoGroupByType)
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
            .padding(embedded ? 18 : 0)
        }
    }

    // MARK: - 文件夹

    private var folders: some View {
        ScrollView {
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
                        Text("Mac 上真实存在的目录。同步的是相对路径，不是绝对路径——iPhone 只能在 App 沙盒里的 /LeoCool。改目录后需要重开 App。")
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

                group("默认结构") {
                    HStack(spacing: 6) {
                        ForEach(state.library.subdirectories, id: \.self) { name in
                            Text(name)
                                .font(.system(size: 11.5))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(
                                    Capsule().fill(PoolTheme.accent.opacity(0.14))
                                )
                                .foregroundStyle(PoolTheme.accent)
                        }
                        Spacer()
                    }
                    Text("缺的目录会在下次连接时自动补建；结构不一致不阻塞同步。取消某个目录只是不再新建，已有内容不会被删。")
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
            .padding(embedded ? 18 : 0)
        }
    }

    // MARK: - 设备

    private var devices: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                group("各设备目录") {
                    ForEach(state.library.remoteDevices) { device in
                        HStack(spacing: 8) {
                            Image(systemName: device.kind.systemImage)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .frame(width: 14)
                            Text(device.name).font(.system(size: 12))
                            if device.isLocal {
                                Text("本机")
                                    .font(.system(size: 9.5))
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 1)
                                    .background(Capsule().fill(Color.secondary.opacity(0.14)))
                            }
                            Text(device.rootPath)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.tertiary)
                            Spacer()
                            let consistency = state.library.directoryConsistency(on: device.id)
                            Text(consistency.missing.isEmpty
                                 ? "\(consistency.matched) / \(state.library.subdirectories.count) 一致"
                                 : "\(consistency.matched) / \(state.library.subdirectories.count) 缺 \(consistency.missing.joined(separator: "、"))")
                                .font(.system(size: 10.5))
                                .foregroundStyle(consistency.missing.isEmpty ? PoolTheme.positive : PoolTheme.warning)
                        }
                        .padding(.vertical, 3)
                    }
                    if state.library.remoteDevices.count <= 1 {
                        Text("还没有其他设备。设备页可以查看怎么让它们出现。")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.tertiary)
                    }
                }
                Text("结构不一致不会阻塞同步，缺失的目录会在下次连接时自动补建；补建失败才会提示。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, embedded ? 18 : 0)
            }
            .padding(embedded ? 18 : 0)
        }
    }

    // MARK: - 高级

    private var advanced: some View {
        ScrollView {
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
            .padding(embedded ? 18 : 0)
        }
    }

    // MARK: - 关于

    private var about: some View {
        VStack(spacing: 10) {
            Image(systemName: "tray.and.arrow.down.fill")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(PoolTheme.accent)
            Text("LeoPool")
                .font(.system(size: 16, weight: .semibold))
            Text("约定式投递，不是同步盘。写时零动作，读时点一次。")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            Text("版本 \(Self.versionText)")
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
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
