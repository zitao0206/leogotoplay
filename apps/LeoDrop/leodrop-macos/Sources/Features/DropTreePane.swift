import UniformTypeIdentifiers
import LeogotoDropKit
import SwiftUI

/// 设备是传输入口。直接拖入另一台设备不改变当前工作区。
struct DropTreePane: View {
    @EnvironmentObject private var state: DropAppState
    @State private var hoveredID: String?

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 5) {
                ForEach(state.dropDevices) { device in
                    deviceRow(device)
                }
                if state.library.prioritizedDevices.isEmpty {
                    Text(DropL("还没有配对的设备")).foregroundStyle(.secondary).padding(.vertical, 16)
                }
                if !state.library.unassignedIncoming.isEmpty { unassignedRow }
                if state.timed.hasSealedItems { timedRow }
            }.padding(.vertical, 4)
        }
    }

    private func deviceRow(_ device: DropDevice) -> some View {
        let targeted = hoveredID == device.id
        return senderRow(
            icon: device.dropSymbol, badgeID: device.id, title: device.displayName,
            subtitle: targeted
                ? "松开以发送"
                : "\(device.isOnline ? DropL("在线") : DropL("离线")) · \(DropDeviceBadge.code(for: device.id))",
            count: state.unreadItems(for: device.id),
            selected: state.route == .drop && state.currentDropDeviceID == device.id,
            online: device.isOnline, status: device.isOnline,
            pinned: state.isPinned(device.id),
            help: DropL("发送给 %@", device.displayName)
        ) {
            state.selectShareDevice(device.id)
            state.open(.drop)
        }
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(targeted ? DropTheme.accent : .clear, lineWidth: 2).padding(.horizontal, 5))
        .onDrop(of: [.fileURL], isTargeted: Binding(
            get: { hoveredID == device.id },
            set: { if $0 { hoveredID = device.id } else if hoveredID == device.id { hoveredID = nil } }
        )) { providers in
            state.queueDropped(providers, to: device)
        }
        .contextMenu {
            Button(state.isPinned(device.id) ? DropL("取消置顶") : DropL("置顶")) {
                state.togglePin(device.id)
            }
            Divider()
            Button(DropL("重命名…")) { state.beginRenameDevice(device) }
            Button(DropL("在 Finder 中显示")) {
                let folder = state.library.paths.acceptRoot
                    .appendingPathComponent(state.library.incomingFolderName(for: device.id), isDirectory: true)
                NSWorkspace.shared.activateFileViewerSelecting([folder])
            }
            Button(DropL("仅从列表移除")) { state.hideDevice(device) }
            Button(DropL("删除接收目录…"), role: .destructive) { state.deleteIncomingFolder(device) }
        }
    }

    /// 老收件不是一台设备，但它在树里和设备是同一层，也该长成同一副样子。
    private var unassignedRow: some View {
        senderRow(
            icon: "questionmark.folder",
            title: "来源不明",
            subtitle: "没记发送方",
            count: state.library.unassignedIncoming.count,
            selected: state.scope == .drop && state.selectedFolder == DropAppState.unassignedIncomingKey,
            online: nil
        ) {
            state.openUnassignedInbox()
        }
    }

    private var timedRow: some View {
        let selected = state.selectedFolder == DropAppState.timedFolderKey
        return TreeRow(
            icon: "clock.badge.checkmark",
            title: "定时信箱",
            badge: state.timed.items.count,
            selected: selected,
            indented: true,
            highlight: true
        ) {
            state.open(.drop)
            state.select(folder: DropAppState.timedFolderKey)
        }
    }

    /// 树里的「发送方」行：一台设备，或者那摞来源不明的老收件。
    /// 两行的高度、缩进、徽标位置必须一致，否则一眼看去像上下级。
    private func senderRow(
        icon: String,
        badgeID: String? = nil,
        title: String,
        subtitle: String,
        count: Int,
        selected: Bool,
        online: Bool?,
        status: Bool? = nil,
        pinned: Bool = false,
        help: String? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                // 徽标高度对齐右侧两行文字的总高；非设备行留同样宽的槽位，缩进才一致。
                if let badgeID {
                    DropDeviceBadgeView(deviceID: badgeID, size: 30)
                        .frame(width: 30)
                } else {
                    Image(systemName: icon)
                        .font(.system(size: 13))
                        .foregroundStyle(online == true ? DropTheme.accent : Color.secondary)
                        .frame(width: 30)
                }

                VStack(alignment: .leading, spacing: 1) {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        if badgeID != nil {
                            DropKindMark(symbol: icon, size: 10.5)
                        }
                        Text(DropL(title))
                            .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                            .lineLimit(1)
                            .layoutPriority(1)
                        if pinned {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(DropTheme.accent)
                                .help(DropL("置顶"))
                        }
                    }
                    HStack(spacing: 4) {
                        if let status {
                            DropDot(tone: status ? .online : .offline, size: 5)
                        }
                        Text(DropL(subtitle))
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 2)

                if count > 0 {
                    DropBadge(count: count, highlighted: online != false)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(selected ? DropTheme.selectionFill : Color.clear)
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
                    .foregroundStyle(selected ? DropTheme.accent : Color.secondary)
                    .frame(width: 16)
                Text(DropL(title))
                    .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                    .lineLimit(1)
                Spacer(minLength: 2)
                if let badge, badge > 0 {
                    DropBadge(count: badge, highlighted: highlight)
                }
            }
            .padding(.leading, indented ? 22 : 9)
            .padding(.trailing, 9)
            .frame(height: DropTheme.rowHeight - 2)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(selected ? DropTheme.selectionFill : Color.clear)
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
            Text(DropL(title))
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

extension DropDevice {
    var dropSymbol: String {
        // 老配对记录有时缺少类型而默认成 Mac，优先参考对端原始名称。
        if kind == .mac && name.localizedCaseInsensitiveContains("iPhone") { return "iphone" }
        if kind == .mac && name.localizedCaseInsensitiveContains("iPad") { return "ipad" }
        return kind.systemImage
    }
}
