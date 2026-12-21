import AppKit
import LeogotoDropKit
import SwiftUI

/// Drop 第三栏的 Message：没有自己的设备侧栏。
///
/// 第二栏选中哪台设备，这里就只显示哪台设备的对话；发送也只投这台设备。
/// 每台设备始终只有一条线程，切换 Deliver / Accept 不会把消息拆成两份。
struct DropMessageThreadPane: View {
    @EnvironmentObject private var state: DropAppState
    @State private var draft = ""
    @State private var isSyncing = false
    /// 多选删除：进选择态后每条气泡前面出现勾选框。
    @State private var selecting = false
    @State private var selection: Set<UUID> = []

    private var activeDevice: DropDevice? { state.currentDropDevice }
    private var visibleMessages: [DropMessage] {
        guard let id = state.currentDropDeviceID else { return [] }
        return state.threadMessages(for: id)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            selectionBar
            Divider().opacity(0.5)
            thread
            Divider().opacity(0.5)
            composer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DropTheme.canvas)
        .onAppear {
            if let id = state.currentDropDeviceID {
                state.messages.markRead(from: id)
            }
        }
        .onChange(of: state.currentDropDeviceID) { _ in
            selecting = false
            selection.removeAll()
            if let id = state.currentDropDeviceID {
                state.messages.markRead(from: id)
            }
        }
    }

    // MARK: - 对话头

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            if let device = activeDevice {
                Image(systemName: device.kind.systemImage)
                    .font(.system(size: 18, weight: .regular))
                    .foregroundStyle(device.isOnline ? DropTheme.accent : Color.secondary)
                    .frame(width: 22)

                VStack(alignment: .leading, spacing: 3) {
                    Text(device.displayName)
                        .font(.system(size: 13.5, weight: .semibold))
                        .lineLimit(1)
                    HStack(spacing: 5) {
                        DropDot(tone: device.isOnline ? .online : .offline, size: 6)
                        Text(device.isOnline
                             ? DropL("在线 · 消息只在两台设备之间传输")
                             : DropL("离线 · 消息会排队，回网补发"))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    Text(DropL("消息"))
                        .font(.system(size: 13.5, weight: .semibold))
                    Text(DropL("先在左侧选择一台设备"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    /// 选择态的条：没有进入选择态时不占高度，进去之后才出现。
    @ViewBuilder
    private var selectionBar: some View {
        if selecting {
            HStack(spacing: 8) {
                Text(selection.isEmpty ? DropL("点消息来选中") : DropL("已选 %lld 条", count: selection.count))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(DropL("全选")) {
                    selection = Set(visibleMessages.map(\.id))
                }
                .controlSize(.small)
                Button(DropL("删除"), role: .destructive) {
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
                Button(DropL("复制")) {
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
                Button(DropL("取消")) {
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
                            detail: "左侧每台设备都有自己的对话；文件与消息都跟着同一台设备走。"
                        )
                    } else if visibleMessages.isEmpty {
                        placeholder(
                            icon: "bubble.left.and.bubble.right",
                            title: DropL("和 %@ 还没有消息", activeDevice?.displayName ?? ""),
                            detail: activeDevice?.isOnline == true
                                ? DropL("随手一两句就发，对端在线就直接送到。")
                                : DropL("它现在离线，消息会排在待发里，回网后补发。")
                        )
                    } else {
                        ForEach(visibleMessages) { message in
                            DropMessageBubble(
                                message: message,
                                selecting: selecting,
                                selected: selection.contains(message.id),
                                onToggleSelect: { toggleSelection(message.id) },
                                onBeginSelection: { beginSelection(with: message.id) }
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
            Text(DropL(title))
                .font(.system(size: 13, weight: .semibold))
            Text(DropL(detail))
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
    }

    private static let bottomAnchor = "leodrop.message.bottom"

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

    private func beginSelection(with id: UUID) {
        selecting = true
        selection = [id]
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
                        DropL("发给 %@…", $0.displayName)
                    } ?? DropL("先在左侧选择一台设备…"))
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
                Text(DropL("⌘↩ 发送 · 只存本地，不生成文件"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Button {
                    syncMessages()
                } label: {
                    if isSyncing {
                        ProgressView()
                            .controlSize(.mini)
                            .frame(width: 14, height: 14)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .help(DropL("同步所有消息会话"))
                .disabled(isSyncing)

                Button {
                    send()
                } label: {
                    Text(DropL("发送"))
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
        guard let id = state.currentDropDeviceID else { return }
        state.sendDraft(draft, to: id)
        draft = ""
    }

    /// 同步按钮：和所有对端交换消息会话，转圈期间禁止重复点击。
    private func syncMessages() {
        guard !isSyncing else { return }
        isSyncing = true
        Task { @MainActor in
            await state.syncAllMessages()
            isSyncing = false
        }
    }
}

/// 一条消息气泡。
struct DropMessageBubble: View {
    @EnvironmentObject private var state: DropAppState
    var message: DropMessage
    var selecting: Bool = false
    var selected: Bool = false
    var onToggleSelect: () -> Void = {}
    var onBeginSelection: () -> Void = {}
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            if selecting {
                Button(action: onToggleSelect) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 15))
                        .foregroundStyle(selected ? DropTheme.accent : Color.secondary)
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
                Text(message.text.trimmingCharacters(in: .whitespacesAndNewlines))
                    .font(.system(size: 12.5))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(message.isMine ? DropTheme.accent.opacity(0.14) : Color.primary.opacity(0.06))
                    )
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 6) {
                    Text(DropL("%@ · %@", message.isMine ? DropL("我") : message.senderName, message.timeText))
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)

                    if hovering {
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(message.text, forType: .string)
                            state.toast = DropL("已复制")
                        } label: {
                            Image(systemName: "doc.on.doc").font(.system(size: 9))
                        }
                        .buttonStyle(.plain)
                        .help(DropL("复制"))
                    }

                    if !message.pendingDeviceIDs.isEmpty {
                        Text(message.pendingDeviceIDs.count == 1
                             ? DropL("离线，回网补发")
                             : DropL("%lld 台离线，回网补发", message.pendingDeviceIDs.count))
                            .font(.system(size: 10))
                            .foregroundStyle(DropTheme.warning)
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
        .contextMenu {
            if !selecting {
                Button(DropL("复制")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(
                        message.text.trimmingCharacters(in: .whitespacesAndNewlines),
                        forType: .string
                    )
                    state.toast = DropL("已复制")
                }
                Button(DropL("多选")) {
                    onBeginSelection()
                }
                Divider()
                Button(DropL("删除"), role: .destructive) {
                    state.messages.delete(message)
                }
            }
        }
    }
}
