import LeogotoPoolKit
import SwiftUI

/// 主窗口：64pt 模块栏 + 内容。
struct PoolRootView: View {
    @EnvironmentObject private var state: PoolAppState
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 0) {
            if state.folderAccess.needsAuthorization {
                PoolFolderGate()
            } else {
                HStack(spacing: 0) {
                    PoolRail()
                    Divider().opacity(0.5)
                    content
                }
            }
        }
        .frame(minWidth: 1_020, minHeight: 660)
        .toolbar { toolbarItems }
        .task { await state.start() }
        .overlay(alignment: .bottom) { toastView }
        .alert("给设备改名", isPresented: Binding(
            get: { state.renamingDeviceID != nil },
            set: { if !$0 { state.renamingDeviceID = nil } }
        )) {
            TextField("设备名称", text: $state.renameDeviceDraft)
            Button("取消", role: .cancel) { state.renamingDeviceID = nil }
            Button("保存") { state.commitRenameDevice() }
        } message: {
            Text("只在本机生效：列表里显示新名字，它发来的文件会落在 Accept/<新名字>/，对端自己改名也盖不掉。")
        }
    }

    @ViewBuilder
    private var content: some View {
        switch state.route {
        case .pool:
            HStack(spacing: 0) {
                PoolTreePane()
                Divider().opacity(0.5)
                PoolFileListPane()
                Divider().opacity(0.5)
                PoolInspectorPane()
            }
        case .messages:
            PoolMessagesPane()
        case .devices:
            PoolDevicesPane()
        case .settings:
            PoolSettingsView(embedded: true)
        }
    }

    @ToolbarContentBuilder
    private var toolbarItems: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            statusPill
            Button {
                Task { await state.library.scan() }
            } label: {
                Label("重新扫描", systemImage: "arrow.clockwise")
            }
            .keyboardShortcut("r", modifiers: .command)
            .help("重新扫描 ~/LeoPool/Share")
            .disabled(state.library.isScanning)

            Button {
                state.syncNow()
            } label: {
                Label("同步", systemImage: "arrow.triangle.2.circlepath")
            }
            .help(state.sync.blockingReason ?? "拉取所有来源的待取内容")
            .disabled(state.sync.onlinePeerCount == 0 || state.sync.phase.isBusy)

            Button {
                state.draft = ""
                openWindow(id: "compose")
            } label: {
                Label("投递", systemImage: "paperplane")
            }
            .keyboardShortcut("d", modifiers: [.command, .shift])
        }
    }

    private var statusPill: some View {
        HStack(spacing: 5) {
            PoolDot(tone: state.sync.phase.isBusy ? .warning : .online)
            Text(state.statusText)
                .font(.system(size: 12, weight: .semibold))
            Text("· \(state.statusDetail)")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .frame(height: 26)
        .background(
            Capsule().fill(Color.secondary.opacity(0.12))
        )
    }

    @ViewBuilder
    private var toastView: some View {
        if let toast = state.toast {
            Text(toast)
                .font(.system(size: 12))
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(.regularMaterial, in: Capsule())
                .padding(.bottom, 18)
                .transition(.opacity)
                .task(id: toast) {
                    try? await Task.sleep(nanoseconds: 2_800_000_000)
                    state.toast = nil
                }
        }
    }
}

/// 最左的 64pt 模块栏。
struct PoolRail: View {
    @EnvironmentObject private var state: PoolAppState

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: "tray.and.arrow.down.fill")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(PoolTheme.accent)
                .frame(height: 34)
                .padding(.top, 10)

            ForEach(PoolRoute.allCases) { route in
                railButton(route)
            }

            Spacer(minLength: 8)

            VStack(spacing: 3) {
                PoolDot(tone: state.sync.onlinePeerCount > 0 ? .online : .offline, size: 6)
                Text("\(state.library.remoteDevices.filter(\.isOnline).count) 台")
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
            }
            .padding(.bottom, 10)
        }
        .frame(width: PoolTheme.railWidth)
        .background(PoolTheme.sidebarBackground)
    }

    private func railButton(_ route: PoolRoute) -> some View {
        let selected = state.route == route
        return Button {
            state.route = route
        } label: {
            VStack(spacing: 3) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: route.systemImage)
                        .font(.system(size: 16, weight: selected ? .semibold : .regular))
                        .frame(width: 22, height: 18)
                    if route == .messages && state.messageBadge > 0 {
                        Text("\(state.messageBadge)")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 3)
                            .frame(minWidth: 13, minHeight: 13)
                            .background(Capsule().fill(PoolTheme.danger))
                            .offset(x: 9, y: -6)
                    }
                }
                Text(route.title)
                    .font(.system(size: 10))
            }
            .foregroundStyle(selected ? PoolTheme.accent : Color.secondary)
            .frame(width: 48, height: 44)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selected ? PoolTheme.selectionFill : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(route.title)
    }
}

/// 沙盒下拿不到 `~/LeoPool/Share` 时的引导页。
struct PoolFolderGate: View {
    @EnvironmentObject private var state: PoolAppState

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "folder.badge.questionmark")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(PoolTheme.accent)
            Text("先给池子一个目录")
                .font(.system(size: 17, weight: .semibold))
            Text(state.folderAccess.lastError ?? "需要一个可以被读写的位置来放池子。")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            Button("选择目录…") {
                state.folderAccess.chooseFolder()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            Text("选好之后需要重新打开一次窗口。Mac 上通常选 ~/LeoPool/Share。")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
