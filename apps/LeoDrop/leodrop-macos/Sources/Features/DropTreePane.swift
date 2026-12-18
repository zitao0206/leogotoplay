import LeogotoDropKit
import SwiftUI

/// 第二栏：设备列表。看哪种内容由第三栏顶部的
/// `Deliver Files / Accept Files / Message` 决定。
///
/// - **Deliver Files**：按「已经投递给它的文件」计数；
/// - **Accept Files**：按「它发给我的文件」计数；
/// - **Message**：按「和它的对话」预览与未读数。
///
/// 每台设备只有一份消息对话；右栏内容始终跟着这里选中的设备走。
struct DropTreePane: View {
    @EnvironmentObject private var state: DropAppState
    var width: CGFloat = DropTheme.treeWidth

    var body: some View {
        VStack(spacing: 0) {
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
                // 三个分栏的设备行身份相同；显式换 identity，避免 LazyVStack
                // 复用旧行，切到 Accept 后副标题还停留在“等待投递”。
                .id(state.boardTab)
            }
            .scrollIndicators(.hidden)
        }
        .padding(.top, 20)
        .frame(width: width)
        .background(DropTheme.sidebarBackground)
        .onAppear { state.selectInitialDropDeviceIfNeeded() }
        .onChange(of: state.dropDevices.map(\.id)) { _ in
            state.selectInitialDropDeviceIfNeeded()
        }
    }

    // MARK: - Deliver Files

    private var deliverDevices: [DropDevice] {
        state.dropDevices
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

    private func deliverRow(_ device: DropDevice) -> some View {
        let delivered = state.library.deliveredFiles(to: device.id).count
        let unsent = state.unsentShareCount(to: device.id)
        let unread = state.threadUnreadCount(for: device.id)
        let presence = device.isOnline ? DropL("在线") : DropL("离线")
        let detail: String
        if delivered > 0 {
            detail = "\(presence) · " + DropL("已送达 %lld 项", delivered)
        } else if unsent > 0 {
            detail = "\(presence) · " + DropUnsentCountText(unsent)
        } else {
            detail = presence
        }
        return senderRow(
            icon: device.kind.systemImage,
            title: device.displayName,
            subtitle: unreadSuffix(detail, unread: unread),
            count: delivered + unsent,
            selected: state.scope.shareDeviceID == device.id,
            online: device.isOnline,
            status: device.isOnline,
            help: DropL("把文件拖到右侧，会直接投递给 %@。", device.displayName)
        ) {
            state.selectShareDevice(device.id)
        }
        .contextMenu {
            Button("重命名…") { state.beginRenameDevice(device) }
        }
    }

    // MARK: - Accept Files

    private var acceptDevices: [DropDevice] {
        state.dropDevices.filter { !state.library.isIncomingFolderHidden($0.id) }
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
            Text(state.dropDevices.isEmpty ? "还没有配对的设备" : "没有显示的接收目录")
                .font(.system(size: 11.5))
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
        }
    }

    private func acceptRow(_ device: DropDevice) -> some View {
        let received = state.library.incomingFiles(from: device.id).count
        let unread = state.threadUnreadCount(for: device.id)
        let presence = device.isOnline ? DropL("在线") : DropL("离线")
        let detail = received == 0
            ? presence
            : "\(presence) · " + DropL("发来 %lld 个", received)
        return senderRow(
            icon: device.kind.systemImage,
            title: device.displayName,
            subtitle: unreadSuffix(detail, unread: unread),
            count: received,
            selected: state.scope.deviceID == device.id,
            online: device.isOnline,
            status: device.isOnline,
            help: DropL("%@ 发过来的文件，落在 ~/LeoDrop/Accept/%@/。", device.displayName, state.library.incomingFolderName(for: device.id))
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

    // MARK: - Message

    @ViewBuilder
    private var messageList: some View {
        if state.dropDevices.isEmpty {
            Text("还没有配对的设备")
                .font(.system(size: 11.5))
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
        } else {
            ForEach(state.dropDevices) { device in
                messageRow(device)
            }
        }
    }

    private func messageRow(_ device: DropDevice) -> some View {
        let notes = state.threadMessages(for: device.id)
        let last = notes.last
        let unread = state.threadUnreadCount(for: device.id)
        let preview: String = {
            guard let last else { return DropL("还没有消息") }
            let body = last.text.replacingOccurrences(of: "\n", with: " ")
            return (last.isMine ? DropL("我：") : "") + body
        }()
        return senderRow(
            icon: device.kind.systemImage,
            title: device.displayName,
            subtitle: preview,
            count: unread,
            selected: state.scope.shareDeviceID == device.id,
            online: device.isOnline,
            status: device.isOnline,
            help: DropL("只和 %@ 对话；切换设备不会换掉这份聊天记录。", device.displayName)
        ) {
            state.selectMessageDeviceInDrop(device.id)
        }
        .contextMenu {
            Button("重命名…") { state.beginRenameDevice(device) }
        }
    }

    /// 消息未读只作为副标题后缀，不抢文件计数的位置。
    private func unreadSuffix(_ base: String, unread: Int) -> String {
        guard unread > 0 else { return base }
        return base + DropL(" · %lld 条未读", unread)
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
            state.selectedFolder = DropAppState.unassignedIncomingKey
            state.scope = .drop
            state.selectingIncoming = true
            state.selectedFileID = state.library.unassignedIncoming.first?.id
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
            state.selectedFolder = DropAppState.timedFolderKey
            state.scope = .drop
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
        status: Bool? = nil,
        help: String? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 13))
                    .foregroundStyle(online == true ? DropTheme.accent : Color.secondary)
                    .frame(width: 16)

                VStack(alignment: .leading, spacing: 1) {
                    Text(DropL(title))
                        .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                        .lineLimit(1)
                        .layoutPriority(1)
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
            .padding(.vertical, 5)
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
