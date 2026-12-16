import AppKit
import LeogotoPoolKit
import SwiftUI

/// 消息页。文字只进这条流，不落成 .md、不进目录树。
struct PoolMessagesPane: View {
    @EnvironmentObject private var state: PoolAppState
    @State private var draft = ""
    /// 多选删除：进选择态后每条气泡前面出现勾选框。
    @State private var selecting = false
    @State private var selection: Set<UUID> = []

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                header
                selectionBar
                Divider().opacity(0.5)
                thread
                Divider().opacity(0.5)
                composer
            }
            Divider().opacity(0.5)
            sideNote
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("收件").font(.system(size: 11)).foregroundStyle(.secondary)
                Text("消息").font(.system(size: 19, weight: .semibold))
                Text("\(max(state.library.remoteDevices.count + 1, 1)) 台设备共用这一条流 · 谁发的都在这里，不建文件")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if !selecting, !state.messages.messages.isEmpty {
                Button("选择") {
                    selecting = true
                }
                .controlSize(.small)
                .help("多选后一起删除")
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
                    selection = Set(state.messages.messages.map(\.id))
                }
                .controlSize(.small)
                Button("删除", role: .destructive) {
                    for id in selection {
                        if let message = state.messages.messages.first(where: { $0.id == id }) {
                            state.messages.delete(message)
                        }
                    }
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
                    if state.messages.messages.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "tray")
                                .font(.system(size: 26, weight: .light))
                                .foregroundStyle(.quaternary)
                            Text("还没有消息")
                                .font(.system(size: 13, weight: .semibold))
                            Text("随手一两句就发，不命名、不建文件。对端在线就直接送到，离线会排队。")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 60)
                    } else {
                        ForEach(state.messages.messages) { message in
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
            .onChange(of: state.messages.messages.count) { _ in
                scrollToLatest(proxy, animated: true)
            }
            .onChange(of: state.messages.messages.last?.id) { _ in
                scrollToLatest(proxy, animated: true)
            }
        }
    }

    private static let bottomAnchor = "leopool.message.bottom"

    private func scrollToLatest(_ proxy: ScrollViewProxy, animated: Bool) {
        guard !state.messages.messages.isEmpty else { return }
        let action = {
            if let last = state.messages.messages.last {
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
            TextEditor(text: $draft)
                .font(.system(size: 13))
                .scrollContentBackground(.hidden)
                .frame(minHeight: 46, maxHeight: 90)
                .padding(6)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(0.05))
                )
                .overlay(alignment: .topLeading) {
                    if draft.isEmpty {
                        Text("回一句，或把 Mac 上的东西发给 iPhone…")
                            .font(.system(size: 13))
                            .foregroundStyle(.tertiary)
                            .padding(.leading, 11)
                            .padding(.top, 14)
                            .allowsHitTesting(false)
                    }
                }

            HStack {
                Text("⌘↩ 发送 · 文字只存本地，不生成文件")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                Spacer()
                Button {
                    send()
                } label: {
                    Text("发送")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var sideNote: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("这是消息，不是文件")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)

                note(
                    title: "① 直接发（默认）",
                    body: "只进这条流，保留 30 天 / 500 条。验证码、临时片段用这条。"
                )
                note(
                    title: "② 值得留的，再归档",
                    body: "hover 消息点归档图标，才写成 Docs/ 下的 .md 文件，参与文件同步。"
                )
                note(
                    title: "③ 不做已读回执",
                    body: "谁读了不告诉你。这类工具里，回执只会制造压力。"
                )

                Text("送达情况")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .padding(.top, 4)

                HStack {
                    Text(state.library.localDevice.name).font(.system(size: 11.5))
                    Spacer()
                    Text("本机").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                ForEach(state.library.prioritizedDevices) { device in
                    HStack {
                        Text(device.displayName).font(.system(size: 11.5))
                        Spacer()
                        Text(PoolL(device.isOnline ? "在线 · 自动送达" : "离线 · 上线后补发"))
                            .font(.system(size: 11))
                            .foregroundStyle(device.isOnline ? Color.secondary : PoolTheme.warning)
                    }
                }

                Text("消息自动投递：两端都在线就立刻送到，不用再点同步。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: PoolTheme.inspectorWidth)
        .background(PoolTheme.inspectorBackground)
    }

    private func note(title: String, body: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(PoolL(title))
                .font(.system(size: 11.5, weight: .semibold))
            Text(PoolL(body))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func send() {
        state.sendDraft(draft)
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
                        Text("\(message.pendingDeviceIDs.count) 台离线，回网补发")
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
