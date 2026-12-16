import LeogotoPoolKit
import SwiftUI

/// 第二栏：196pt 目录树。只放目录，不放内容。
///
/// 两段的方向必须一眼分清：
/// - **Share**：按在线设备展示"我已经投递给它的"，加上本机的定时信箱；
/// - **Accept**：每台设备一行，清单一律是"它发给我的"，加一摞老收件 `来源不明`。
struct PoolTreePane: View {
    @EnvironmentObject private var state: PoolAppState

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionLabel(title: "Share")

            ForEach(shareDevices) { device in
                shareRow(device)
            }
            if shareDevices.isEmpty {
                Text("没有在线设备")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
            }
            if state.timed.hasSealedItems {
                timedRow
            }

            SectionLabel(title: "Accept")

            if !state.library.unassignedIncoming.isEmpty {
                unassignedRow
            }
            ForEach(pairedDevices) { device in
                deviceRow(device)
            }
            if pairedDevices.isEmpty, state.library.unassignedIncoming.isEmpty {
                Text(state.library.prioritizedDevices.isEmpty ? "还没有配对的设备" : "没有显示的接收目录")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
            }

            Spacer(minLength: 0)
        }
        .padding(.top, 20)
        .frame(width: PoolTheme.treeWidth)
        .background(PoolTheme.sidebarBackground)
    }

    /// 手钉的在上，其次在线设备，最后按名字——和设备页保持一致。
    private var pairedDevices: [PoolDevice] {
        state.library.prioritizedDevices.filter {
            !state.library.isIncomingFolderHidden($0.id)
        }
    }

    /// Share 下面只展示「已配对且在线」的设备。离线设备不显示，
    /// 因为这时拖文件也没有投递目标。
    private var shareDevices: [PoolDevice] {
        state.library.prioritizedDevices.filter {
            $0.isOnline && state.library.isPaired($0.id)
        }
    }

    private func shareRow(_ device: PoolDevice) -> some View {
        let delivered = state.library.deliveredFiles(to: device.id).count
        return senderRow(
            icon: device.kind.systemImage,
            title: device.displayName,
            subtitle: delivered == 0 ? PoolL("等待投递") : PoolL("已投递 %lld 个", delivered),
            count: delivered,
            selected: state.scope.shareDeviceID == device.id,
            online: true,
            pinned: device.isPinned,
            help: PoolL("只显示在线设备；把文件拖到右侧，会直接投递给 %@。", device.displayName)
        ) {
            state.selectShareDevice(device.id)
        }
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

    private func deviceRow(_ device: PoolDevice) -> some View {
        let received = state.library.incomingFiles(from: device.id).count
        return senderRow(
            icon: device.kind.systemImage,
            title: device.displayName,
            subtitle: received == 0 ? PoolL("还没发过东西") : PoolL("发来 %lld 个", received),
            count: received,
            selected: state.scope.deviceID == device.id,
            online: device.isOnline,
            pinned: device.isPinned,
            help: PoolL("%@ 发过来的文件，落在 ~/LeoPool/Accept/%@/。", device.displayName, state.library.incomingFolderName(for: device.id))
        ) {
            state.select(deviceID: device.id)
        }
        .contextMenu {
            Button(device.isPinned ? "取消置顶" : "置顶") { state.library.togglePinned(id: device.id) }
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

    /// 树里的「发送方」行：一台设备，或者那摞来源不明的老收件。
    /// 两行的高度、缩进、徽标位置必须一致，否则一眼看去像上下级。
    private func senderRow(
        icon: String,
        title: String,
        subtitle: String,
        count: Int,
        selected: Bool,
        online: Bool?,
        pinned: Bool = false,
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
                    HStack(spacing: 4) {
                        Text(PoolL(title))
                            .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                            .lineLimit(1)
                            .layoutPriority(1)
                        if pinned {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(PoolTheme.accent)
                                .help("已置顶")
                        }
                    }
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
