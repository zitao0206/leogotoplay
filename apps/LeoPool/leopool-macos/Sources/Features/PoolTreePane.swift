import LeogotoPoolKit
import SwiftUI

/// 第二栏：196pt 目录树。只放目录，不放内容。
///
/// 两段的方向必须一眼分清：
/// - **池子**：只有 `我的 Share`——"我要分享给别人的"，加上本机的定时信箱；
/// - **设备目录**：每台设备一行，清单一律是"它发给我的"，加一摞老收件 `来源不明`。
struct PoolTreePane: View {
    @EnvironmentObject private var state: PoolAppState

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            statusHeader

            SectionLabel(title: "池子", actionTitle: "更换本机目录") {
                state.route = .settings
            }

            poolRow
            if state.timed.hasSealedItems {
                timedRow
            }

            SectionLabel(title: "设备目录", actionTitle: "添加设备") {
                state.showingPairing = true
            }

            if !state.library.unassignedIncoming.isEmpty {
                unassignedRow
            }
            ForEach(pairedDevices) { device in
                deviceRow(device)
            }
            if pairedDevices.isEmpty, state.library.unassignedIncoming.isEmpty {
                Text("还没有配对的设备")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
            }

            Spacer(minLength: 0)
        }
        .frame(width: PoolTheme.treeWidth)
        .background(PoolTheme.sidebarBackground)
    }

    /// 手钉的在上，其次在线设备，最后按名字——和设备页保持一致。
    private var pairedDevices: [PoolDevice] {
        state.library.prioritizedDevices
    }

    private var statusHeader: some View {
        HStack(spacing: 6) {
            PoolDot(tone: state.sync.onlinePeerCount > 0 ? .online : .offline)
            Text(state.statusText)
                .font(.system(size: 12, weight: .semibold))
            Text(state.statusDetail)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.top, 12)
        .padding(.bottom, 4)
    }

    /// 我的 Share：这台机器能发出去的东西，永远排在最上面。
    private var poolRow: some View {
        let selected = state.scope == .pool && state.selectedFolder == nil
        return TreeRow(
            icon: "paperplane",
            title: "我的 Share",
            badge: state.library.files.count,
            selected: selected
        ) {
            state.select(folder: nil)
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
            subtitle: received == 0 ? "还没发过东西" : "发来 \(received) 个",
            count: received,
            selected: state.scope.deviceID == device.id,
            online: device.isOnline,
            pinned: device.isPinned,
            help: "\(device.displayName) 发过来的文件，落在 ~/LeoPool/Accept/\(state.library.incomingFolderName(for: device.id))/"
        ) {
            state.select(deviceID: device.id)
        }
        .contextMenu {
            Button(device.isPinned ? "取消置顶" : "置顶") { state.library.togglePinned(id: device.id) }
            Button("重命名…") { state.beginRenameDevice(device) }
            Button("在 Finder 中显示") {
                NSWorkspace.shared.activateFileViewerSelecting(
                    [state.library.paths.acceptURL(forRelativePath: "")]
                )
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
                        if pinned { PoolPinBadge() }
                        Text(title)
                            .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                            .lineLimit(1)
                    }
                    Text(subtitle)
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
                Text(title)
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
    var actionTitle: String
    var action: () -> Void

    var body: some View {
        HStack {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
            Spacer()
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
        .padding(.horizontal, 12)
        .padding(.top, 12)
        .padding(.bottom, 3)
    }
}
