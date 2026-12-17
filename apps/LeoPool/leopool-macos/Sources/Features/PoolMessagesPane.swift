import AppKit
import LeogotoPoolKit
import SwiftUI

/// 消息页。左侧是已配对设备，右侧只显示当前设备的对话。
struct PoolMessagesPane: View {
    @EnvironmentObject private var state: PoolAppState
    @State private var draft = ""
    /// 多选删除：进选择态后每条气泡前面出现勾选框。
    @State private var selecting = false
    @State private var selection: Set<UUID> = []

    private var activeDevice: PoolDevice? { state.activeMessageDevice }
    private var visibleMessages: [PoolMessage] {
        guard let id = state.activeMessageDeviceID else { return [] }
        return state.threadMessages(for: id)
    }

    var body: some View {
        HStack(spacing: 0) {
            deviceSidebar

            Rectangle()
                .fill(PoolTheme.hairline)
                .frame(width: 1)
                .padding(.vertical, 12)

            VStack(spacing: 0) {
                header
                selectionBar
                Divider().opacity(0.5)
                thread
                Divider().opacity(0.5)
                composer
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(PoolTheme.canvas)
        .onChange(of: state.activeMessageDeviceID) { _ in
            selecting = false
            selection.removeAll()
        }
    }

    // MARK: - 设备一览

    private var deviceSidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionLabel(title: "设备")

            if state.messageDevices.isEmpty {
                Text("还没有配对的设备")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
            } else {
                ForEach(state.messageDevices) { device in
                    deviceRow(device)
                }
            }

            Spacer(minLength: 0)
        }
        .frame(width: PoolTheme.treeWidth)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(PoolTheme.sidebarBackground)
    }

    private func deviceRow(_ device: PoolDevice) -> some View {
        let selected = state.activeMessageDeviceID == device.id
        let pending = state.threadPendingCount(for: device.id)
        let unread = state.threadUnreadCount(for: device.id)
        let count = state.threadMessages(for: device.id).count
        let subtitle: String = {
            if pending > 0 { return PoolL("%lld 条待发", pending) }
            if count == 0 { return device.isOnline ? PoolL("在线 · 还没有消息") : PoolL("离线") }
            return device.isOnline ? PoolL("在线 · %lld 条消息", count) : PoolL("离线 · %lld 条消息", count)
        }()

        return Button {
            state.selectMessageDevice(device)
            selecting = false
            selection.removeAll()
        } label: {
            HStack(spacing: 7) {
                Image(systemName: device.kind.systemImage)
                    .font(.system(size: 13))
                    .foregroundStyle(device.isOnline ? PoolTheme.accent : Color.secondary)
                    .frame(width: 16)

                VStack(alignment: .leading, spacing: 1) {
                    Text(device.displayName)
                        .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 2)

                if unread > 0 {
                    PoolBadge(count: unread, highlighted: true)
                } else if pending > 0 {
                    PoolBadge(count: pending, highlighted: true)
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
        .help(device.isOnline
              ? PoolL("和 %@ 的对话；它现在在线。", device.displayName)
              : PoolL("和 %@ 的对话；离线消息会排队。", device.displayName))
    }

    // MARK: - 对话头

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("收件").font(.system(size: 11)).foregroundStyle(.secondary)
                Text("消息").font(.system(size: 19, weight: .semibold))
                if let device = activeDevice {
                    Text(device.isOnline
                         ? PoolL("与 %@ 的对话 · 只在这两台设备之间传输", device.displayName)
                         : PoolL("与 %@ 的对话 · 离线消息会排队，回网补发", device.displayName))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    Text("在左侧选择一台设备开始对话")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            if !selecting, !visibleMessages.isEmpty {
                Button("选择") {
                    selecting = true
                }
                .controlSize(.small)
                .help("多选后可复制或删除")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    /// 选择态的条：没有进入选择态时不占高度，进去之后才出现。
    @ViewBuilder
    private var selectionBar: some View {
        if selecting {
            HStack(spacing: 8) {
                Text(selection.isEmpty ? "点消息来选中" : "已选 \(selection.count) 条")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("全选") {
                    selection = Set(visibleMessages.map(\.id))
                }
                .controlSize(.small)
                Button("删除", role: .destructive) {
                    for id in selection {
                        if let message = visibleMessages.first(where: { $0.id == id }) {
                            state.messages.delete(message)
                        }
                    }
                    selection.removeAll()
                    selecting = false
                }
                .controlSize(.small)
                .disabled(selection.isEmpty)
                Button("复制") {
                    let texts = visibleMessages
                        .filter { selection.contains($0.id) }
                        .map(\.text)
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(texts.joined(separator: "\n"), forType: .string)
                    selection.removeAll()
                    selecting = false
                }
                .controlSize(.small)
                .disabled(selection.isEmpty)
                Button("取消") {
                    selection.removeAll()
                    selecting = false
                }
                .controlSize(.small)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .background(Color.primary.opacity(0.035))
        }
    }

    private var thread: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if activeDevice == nil {
                        placeholder(
                            icon: "laptopcomputer",
                            title: "先选择一台设备",
                            detail: "左侧每台设备都有自己的对话；消息不会混在一起。"
                        )
                    } else if visibleMessages.isEmpty {
                        placeholder(
                            icon: "tray",
                            title: PoolL("和 %@ 还没有消息", activeDevice?.displayName ?? ""),
                            detail: activeDevice?.isOnline == true
                                ? "随手一两句就发，对端在线就直接送到。"
                                : "它现在离线，消息会排在待发里，回网后补发。"
                        )
                    } else {
                        ForEach(visibleMessages) { message in
                            PoolMessageBubble(
                                message: message,
                                selecting: selecting,
                                selected: selection.contains(message.id),
                                onToggleSelect: { toggleSelection(message.id) }
                            )
                            .id(message.id)
                        }
                        // 滚到底的锚点：新消息进来时直接贴住最后一条。
                        Color.clear
                            .frame(height: 1)
                            .id(Self.bottomAnchor)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
            }
            .onAppear { scrollToLatest(proxy, animated: false) }
            .onChange(of: visibleMessages.count) { _ in
                scrollToLatest(proxy, animated: true)
            }
            .onChange(of: visibleMessages.last?.id) { _ in
                scrollToLatest(proxy, animated: true)
            }
        }
    }

    private func placeholder(icon: String, title: String, detail: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(.quaternary)
            Text(title)
                .font(.system(size: 13, weight: .semibold))
            Text(detail)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
    }

    private static let bottomAnchor = "leopool.message.bottom"

    private func scrollToLatest(_ proxy: ScrollViewProxy, animated: Bool) {
        guard !visibleMessages.isEmpty else { return }
        let action = {
            if let last = visibleMessages.last {
                proxy.scrollTo(last.id, anchor: .bottom)
            }
            proxy.scrollTo(Self.bottomAnchor, anchor: .bottom)
        }
        if animated {
            withAnimation(.easeOut(duration: 0.22)) { action() }
        } else {
            action()
        }
    }

    private func toggleSelection(_ id: UUID) {
        if selection.contains(id) {
            selection.remove(id)
        } else {
            selection.insert(id)
        }
    }

    private var composer: some View {
        VStack(spacing: 6) {
            ZStack(alignment: .topLeading) {
                TextEditor(text: $draft)
                    .font(.system(size: 13))
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 7)
                    .frame(minHeight: 54, maxHeight: 96)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.primary.opacity(0.05))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                    )

                if draft.isEmpty {
                    Text(activeDevice.map {
                        PoolL("发给 %@…", $0.displayName)
                    } ?? "先选择一台设备…")
                        .font(.system(size: 13))
                        .foregroundStyle(.tertiary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 12)
                        .padding(.trailing, 12)
                        .padding(.top, 9)
                        .allowsHitTesting(false)
                }
            }

            HStack {
                Text("⌘↩ 发送 · 只存本地，不生成文件")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Button {
                    send()
                } label: {
                    Text("发送")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!canSend)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var canSend: Bool {
        activeDevice != nil
            && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func send() {
        state.sendDraft(draft, to: state.activeMessageDeviceID)
        draft = ""
    }
}

/// 一条消息气泡。
struct PoolMessageBubble: View {
    @EnvironmentObject private var state: PoolAppState
    var message: PoolMessage
    var selecting: Bool = false
    var selected: Bool = false
    var onToggleSelect: () -> Void = {}
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            if selecting {
                Button(action: onToggleSelect) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 15))
                        .foregroundStyle(selected ? PoolTheme.accent : Color.secondary)
                }
                .buttonStyle(.plain)
                .padding(.top, 5)
            }
            if message.isMine { Spacer(minLength: 40) }

            Image(systemName: message.isMine ? "laptopcomputer" : "iphone")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(width: 16, height: 16)
                .padding(.top, 3)

            VStack(alignment: message.isMine ? .trailing : .leading, spacing: 3) {
                Text(message.text)
                    .font(.system(size: 12.5))
                    .textSelection(.enabled)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(message.isMine ? PoolTheme.accent.opacity(0.14) : Color.primary.opacity(0.06))
                    )
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 6) {
                    Text(PoolL("%@ · %@", message.isMine ? PoolL("我") : message.senderName, message.timeText))
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)

                    if hovering {
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(message.text, forType: .string)
                        } label: {
                            Image(systemName: "doc.on.doc").font(.system(size: 9))
                        }
                        .buttonStyle(.plain)
                        .help("复制")

                        Button {
                            state.archive(message)
                        } label: {
                            Image(systemName: "archivebox").font(.system(size: 9))
                        }
                        .buttonStyle(.plain)
                        .help("归档成 Docs/ 下的 .md")

                        Button {
                            state.messages.delete(message)
                        } label: {
                            Image(systemName: "xmark").font(.system(size: 9))
                        }
                        .buttonStyle(.plain)
                        .help("删除")
                    }

                    if message.isArchived {
                        Text("已归档").font(.system(size: 10)).foregroundStyle(.tertiary)
                    }
                    if !message.pendingDeviceIDs.isEmpty {
                        Text(message.pendingDeviceIDs.count == 1
                             ? "离线，回网补发"
                             : PoolL("%lld 台离线，回网补发", message.pendingDeviceIDs.count))
                            .font(.system(size: 10))
                            .foregroundStyle(PoolTheme.warning)
                    }
                }
            }

            if !message.isMine { Spacer(minLength: 40) }
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture {
            if selecting { onToggleSelect() }
        }
    }
}
