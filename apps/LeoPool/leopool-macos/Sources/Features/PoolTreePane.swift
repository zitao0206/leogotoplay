import LeogotoPoolKit
import SwiftUI

/// 第二栏：先选方向，再选设备。
///
/// - **Deliver Files**：列出所有已配对设备，按「已经投递给它的文件」计数；
/// - **Accept Files**：列出所有已配对设备，按「它发给我的文件」计数。
///
/// 每台设备只有一份消息对话；第三栏切到 Message 时，跟着这里选中的设备走。
struct PoolTreePane: View {
    @EnvironmentObject private var state: PoolAppState

    var body: some View {
        VStack(spacing: 0) {
            boardTabs

            Rectangle()
                .fill(PoolTheme.hairline)
                .frame(height: 1)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    switch state.boardTab {
                    case .deliver:
                        deliverList
                    case .accept:
                        acceptList
                    }
                }
                .padding(.top, 6)
                .padding(.bottom, 10)
                // 两个分栏的设备行身份相同；显式换 identity，避免 LazyVStack
                // 复用旧行，切到 Accept 后副标题还停留在“等待投递”。
                .id(state.boardTab)
            }
            .scrollIndicators(.hidden)
        }
        .padding(.top, 20)
        .frame(width: PoolTheme.treeWidth)
        .background(PoolTheme.sidebarBackground)
        .onAppear { state.selectInitialPoolDeviceIfNeeded() }
        .onChange(of: state.poolDevices.map(\.id)) { _ in
            state.selectInitialPoolDeviceIfNeeded()
        }
    }

    // MARK: - 方向 Tab

    private var boardTabs: some View {
        HStack(spacing: 2) {
            ForEach(PoolBoardTab.allCases) { tab in
                let selected = state.boardTab == tab
                Button {
                    state.selectBoardTab(tab)
                } label: {
                    Text(tab.title)
                        .font(.system(size: 10.5, weight: selected ? .semibold : .regular))
                        .foregroundStyle(selected ? Color.primary : Color.secondary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(selected ? Color.primary.opacity(0.10) : Color.clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
    }

    // MARK: - Deliver Files

    private var deliverDevices: [PoolDevice] {
        state.poolDevices
    }

    @ViewBuilder
    private var deliverList: some View {
        if deliverDevices.isEmpty {
            Text("还没有配对的设备")
                .font(.system(size: 11.5))
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
        } else {
            ForEach(deliverDevices) { device in
                deliverRow(device)
            }
        }

        if state.timed.hasSealedItems {
            timedRow
        }
    }

    private func deliverRow(_ device: PoolDevice) -> some View {
        let delivered = state.library.deliveredFiles(to: device.id).count
        let unread = state.threadUnreadCount(for: device.id)
        let base = delivered == 0
            ? PoolL("等待投递")
            : PoolL("已投递 %lld 个", delivered)
        return senderRow(
            icon: device.kind.systemImage,
            title: device.displayName,
            subtitle: unreadSuffix(base, unread: unread),
            count: delivered,
            selected: state.scope.shareDeviceID == device.id,
            online: device.isOnline,
            help: PoolL("把文件拖到右侧，会直接投递给 %@。", device.displayName)
        ) {
            state.selectShareDevice(device.id)
        }
        .contextMenu {
            Button("重命名…") { state.beginRenameDevice(device) }
        }
    }

    // MARK: - Accept Files

    private var acceptDevices: [PoolDevice] {
        state.poolDevices.filter { !state.library.isIncomingFolderHidden($0.id) }
    }

    @ViewBuilder
    private var acceptList: some View {
        if !state.library.unassignedIncoming.isEmpty {
            unassignedRow
        }

        ForEach(acceptDevices) { device in
            acceptRow(device)
        }

        if acceptDevices.isEmpty, state.library.unassignedIncoming.isEmpty {
            Text(state.poolDevices.isEmpty ? "还没有配对的设备" : "没有显示的接收目录")
                .font(.system(size: 11.5))
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
        }
    }

    private func acceptRow(_ device: PoolDevice) -> some View {
        let received = state.library.incomingFiles(from: device.id).count
        let unread = state.threadUnreadCount(for: device.id)
        let base = received == 0
            ? PoolL("还没发过东西")
            : PoolL("发来 %lld 个", received)
        return senderRow(
            icon: device.kind.systemImage,
            title: device.displayName,
            subtitle: unreadSuffix(base, unread: unread),
            count: received,
            selected: state.scope.deviceID == device.id,
            online: device.isOnline,
            help: PoolL("%@ 发过来的文件，落在 ~/LeoPool/Accept/%@/。", device.displayName, state.library.incomingFolderName(for: device.id))
        ) {
            state.select(deviceID: device.id)
        }
        .contextMenu {
            Button("重命名…") { state.beginRenameDevice(device) }
            Button("在 Finder 中显示") {
                let folder = state.library.paths.acceptRoot
                    .appendingPathComponent(state.library.incomingFolderName(for: device.id), isDirectory: true)
                NSWorkspace.shared.activateFileViewerSelecting([folder])
            }
            Divider()
            Button("删除接收目录…", role: .destructive) {
                state.deleteIncomingFolder(device)
            }
        }
    }

    /// 消息未读只作为副标题后缀，不抢文件计数的位置。
    private func unreadSuffix(_ base: String, unread: Int) -> String {
        guard unread > 0 else { return base }
        return base + PoolL(" · %lld 条未读", unread)
    }

    /// 老收件不是一台设备，但它在树里和设备是同一层，也该长成同一副样子。
    private var unassignedRow: some View {
        senderRow(
            icon: "questionmark.folder",
            title: "来源不明",
            subtitle: "没记发送方",
            count: state.library.unassignedIncoming.count,
            selected: state.scope == .pool && state.selectedFolder == PoolAppState.unassignedIncomingKey,
            online: nil
        ) {
            state.selectedFolder = PoolAppState.unassignedIncomingKey
            state.scope = .pool
            state.selectingIncoming = true
            state.selectedFileID = state.library.unassignedIncoming.first?.id
        }
    }

    private var timedRow: some View {
        let selected = state.selectedFolder == PoolAppState.timedFolderKey
        return TreeRow(
            icon: "clock.badge.checkmark",
            title: "定时信箱",
            badge: state.timed.items.count,
            selected: selected,
            indented: true,
            highlight: true
        ) {
            state.selectedFolder = PoolAppState.timedFolderKey
            state.scope = .pool
            state.selectedFileID = nil
        }
    }

    /// 树里的「发送方」行：一台设备，或者那摞来源不明的老收件。
    /// 两行的高度、缩进、徽标位置必须一致，否则一眼看去像上下级。
    private func senderRow(
        icon: String,
        title: String,
        subtitle: String,
        count: Int,
        selected: Bool,
        online: Bool?,
        help: String? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 13))
                    .foregroundStyle(online == true ? PoolTheme.accent : Color.secondary)
                    .frame(width: 16)

                VStack(alignment: .leading, spacing: 1) {
                    Text(PoolL(title))
                        .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                        .lineLimit(1)
                        .layoutPriority(1)
                    Text(PoolL(subtitle))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 2)

                if count > 0 {
                    PoolBadge(count: count, highlighted: online != false)
                }
                if let online {
                    PoolDot(tone: online ? .online : .offline, size: 6)
                } else {
                    // 没有在线点也要占掉同样的宽度，徽标才和设备的右边对齐。
                    Color.clear.frame(width: 6, height: 6)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(selected ? PoolTheme.selectionFill : Color.clear)
            )
            .contentShape(Rectangle())
            .help(help ?? "")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 6)
    }
}

/// 树里的一行。
struct TreeRow: View {
    var icon: String
    var title: String
    var badge: Int?
    var selected: Bool
    var indented: Bool = false
    var highlight: Bool = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 12.5))
                    .foregroundStyle(selected ? PoolTheme.accent : Color.secondary)
                    .frame(width: 16)
                Text(PoolL(title))
                    .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                    .lineLimit(1)
                Spacer(minLength: 2)
                if let badge, badge > 0 {
                    PoolBadge(count: badge, highlighted: highlight)
                }
            }
            .padding(.leading, indented ? 22 : 9)
            .padding(.trailing, 9)
            .frame(height: PoolTheme.rowHeight - 2)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(selected ? PoolTheme.selectionFill : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 6)
    }
}

/// 树里的分组标题，右侧带一个「+」。
struct SectionLabel: View {
    var title: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        HStack {
            Text(PoolL(title))
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
            Spacer()
            if let action, let actionTitle {
                Button(action: action) {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.tertiary)
                        .frame(width: 16, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(actionTitle)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 12)
        .padding(.bottom, 3)
    }
}
