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

    private var pairedDevices: [PoolDevice] {
        state.library.remoteDevices.filter { !$0.isLocal }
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

    private var unassignedRow: some View {
        let selected = state.selectedFolder == PoolAppState.unassignedIncomingKey
        return TreeRow(
            icon: "questionmark.folder",
            title: "来源不明",
            badge: state.library.unassignedIncoming.count,
            selected: selected,
            indented: true
        ) {
            state.selectedFolder = PoolAppState.unassignedIncomingKey
            state.scope = .pool
            state.selectedFileID = nil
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
        let selected = state.scope.deviceID == device.id
        let received = state.library.incomingFiles(from: device.id).count
        return Button {
            state.select(deviceID: device.id)
        } label: {
            HStack(spacing: 7) {
                Image(systemName: device.kind.systemImage)
                    .font(.system(size: 13))
                    .foregroundStyle(device.isOnline ? PoolTheme.accent : Color.secondary)
                    .frame(width: 16)

                VStack(alignment: .leading, spacing: 1) {
                    Text(device.name)
                        .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                        .lineLimit(1)
                    // 这里只谈"它发给我多少"，不显示它那边的 Share 路径——
                    // 路径一露，方向就又混了。
                    Text(received == 0 ? "还没发过东西" : "发来 \(received) 个")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 2)

                if received > 0 {
                    PoolBadge(count: received, highlighted: true)
                }
                PoolDot(tone: device.isOnline ? .online : .offline, size: 6)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(selected ? PoolTheme.selectionFill : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 6)
        .help("\(device.name) 发过来的文件，落在 ~/LeoPool/Accept/\(PoolPaths.deviceFolderName(from: device.name))/")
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
