import LeogotoPoolKit
import SwiftUI

/// 第二栏：196pt 目录树。只放目录，不放内容。
///
/// 分两段：
/// - **池子**：`我的 Share`（我能发出去的），下面是每台配过的设备送来的一摞；
/// - **设备目录**：每台的真实路径 + 在线点，点进去看它那边的目录。
struct PoolTreePane: View {
    @EnvironmentObject private var state: PoolAppState

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            statusHeader

            SectionLabel(title: "池子", actionTitle: "更换本机目录") {
                state.route = .settings
            }

            poolRow
            ForEach(pairedDevices) { device in
                incomingRow(device)
            }
            if !state.library.unassignedIncoming.isEmpty {
                unassignedRow
            }
            if state.timed.hasSealedItems {
                timedRow
            }

            SectionLabel(title: "设备目录", actionTitle: "添加设备") {
                state.showingPairing = true
            }

            ForEach(pairedDevices) { device in
                deviceRow(device)
            }
            if pairedDevices.isEmpty {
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

    /// 某台设备送来的那一摞，挂在设备名下面。
    private func incomingRow(_ device: PoolDevice) -> some View {
        let key = PoolAppState.incomingKey(deviceID: device.id)
        let selected = state.scope == .pool && state.selectedFolder == key
        let files = state.library.incomingFiles(from: device.id)
        return TreeRow(
            icon: "tray.and.arrow.down",
            title: device.name,
            badge: files.count,
            selected: selected,
            indented: true,
            highlight: files.isEmpty == false
        ) {
            state.selectedFolder = key
            state.scope = .pool
            state.selectedFileID = nil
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
                    Text(device.rootPath)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 2)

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
        .help("\(device.name) 的真实路径：\(device.rootPath)")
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
