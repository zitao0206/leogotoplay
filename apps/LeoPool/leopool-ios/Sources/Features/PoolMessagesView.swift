import SwiftUI
import UIKit
import LeogotoPoolKit

/// Pool 第三栏 Message：只显示当前设备的对话。
///
/// 设备由 Pool 顶部的设备栏决定，这里不再做第二套设备列表。
/// 发送、未读、已读都跟着 `peer` 走。
struct PoolMessageThreadView: View {
    @EnvironmentObject private var model: PoolAppModel
    let peer: PoolPeer

    @State private var draft = ""
    @State private var showEmojiPanel = false
    @State private var selecting = false
    @State private var selection: Set<String> = []
    @FocusState private var isComposing: Bool

    private var visibleMessages: [PoolNote] { model.messages(for: peer) }

    private static let quickEmojis = [
        "😀", "😄", "😁", "😂", "😊", "😍", "😘", "😎",
        "🤔", "😅", "😭", "😡", "👍", "👏", "🙏", "💪",
        "🎉", "❤️", "🔥", "✨", "✅", "👌", "🤝", "🚀",
    ]

    var body: some View {
        VStack(spacing: 0) {
            if selecting {
                selectionHeader
            }

            if visibleMessages.isEmpty {
                Spacer(minLength: 0)
                PoolEmptyState(
                    icon: "bubble.left",
                    title: "和 \(model.shortName(peer.name)) 还没有消息",
                    detail: peer.isOnline
                        ? "发一句试试；消息只在这两台设备之间传输。"
                        : "这台设备当前离线，消息会排队，回网后补发。"
                )
                Spacer(minLength: 0)
            } else {
                thread
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if selecting {
                selectionActions
            } else {
                composer
            }
        }
        .background(Color.poolSelected)
        .scrollDismissesKeyboard(.immediately)
        .onAppear {
            model.refreshMessages()
            model.markMessagesRead(for: peer)
        }
        .onChange(of: peer.id) { _, _ in
            endSelection()
            isComposing = false
            model.markMessagesRead(for: peer)
        }
        .onChange(of: visibleMessages.count) { _, _ in
            model.markMessagesRead(for: peer)
        }
        .onChange(of: isComposing) { _, focused in
            if focused { showEmojiPanel = false }
        }
        .onDisappear {
            endSelection()
            isComposing = false
        }
    }

    // MARK: - 对话

    private static let bottomAnchor = "leopool.note.bottom"

    private var thread: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 10) {
                    if let first = visibleMessages.first {
                        Text(dayLabel(first.at))
                            .font(.system(size: 10.5))
                            .foregroundStyle(Color.poolInk3)
                            .padding(.top, 2)
                            .padding(.bottom, 4)
                    }

                    ForEach(visibleMessages) { note in
                        interactiveBubble(note)
                            .id(note.id)
                    }
                    Color.clear.frame(height: 1).id(Self.bottomAnchor)
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 14)
            }
            .scrollIndicators(.hidden)
            .defaultScrollAnchor(.bottom)
            .onAppear { scheduleScrollToLatest(proxy, animated: false) }
            .onChange(of: visibleMessages.count) { _, _ in
                scheduleScrollToLatest(proxy, animated: true)
            }
            .onChange(of: visibleMessages.last?.id) { _, _ in
                scheduleScrollToLatest(proxy, animated: true)
            }
            .onChange(of: isComposing) { _, focused in
                if focused {
                    scheduleScrollToLatest(proxy, animated: true, delay: 0.32)
                }
            }
            .onChange(of: showEmojiPanel) { _, _ in
                scheduleScrollToLatest(proxy, animated: true, delay: 0.24)
            }
            .onChange(of: selecting) { _, on in
                if on {
                    scheduleScrollToLatest(proxy, animated: true, delay: 0.3)
                }
            }
        }
    }

    private func scheduleScrollToLatest(
        _ proxy: ScrollViewProxy,
        animated: Bool,
        delay: Double = 0.08
    ) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            scrollToLatest(proxy, animated: animated)
        }
    }

    private func scrollToLatest(_ proxy: ScrollViewProxy, animated: Bool) {
        guard let last = visibleMessages.last else { return }
        let action = {
            proxy.scrollTo(last.id, anchor: .bottom)
            proxy.scrollTo(Self.bottomAnchor, anchor: .bottom)
        }
        if animated {
            withAnimation(.easeOut(duration: 0.2)) { action() }
        } else {
            action()
        }
    }

    private func dayLabel(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "今天" }
        if calendar.isDateInYesterday(date) { return "昨天" }
        return date.formatted(.dateTime.month().day())
    }

    @ViewBuilder
    private func interactiveBubble(_ note: PoolNote) -> some View {
        if selecting {
            noteBubble(note)
                .onTapGesture { toggleSelection(note.id) }
        } else {
            noteBubble(note)
                .contextMenu {
                    Button {
                        copyToPasteboard([note])
                    } label: {
                        Label(PoolL("复制"), systemImage: "doc.on.doc")
                    }
                    Button {
                        beginSelection(with: note.id)
                    } label: {
                        Label(PoolL("多选"), systemImage: "checkmark.circle")
                    }
                    Divider()
                    Button(role: .destructive) {
                        model.removeMessages(ids: [note.id])
                    } label: {
                        Label(PoolL("删除"), systemImage: "trash")
                    }
                }
        }
    }

    private func noteBubble(_ note: PoolNote) -> some View {
        HStack(alignment: .bottom, spacing: selecting ? 6 : 8) {
            if note.isMine { Spacer(minLength: selecting ? 24 : 44) }

            if selecting {
                Image(systemName: selection.contains(note.id) ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20, weight: .regular))
                    .foregroundStyle(selection.contains(note.id) ? Color.poolAccent : Color.poolInk3)
                    .frame(width: 24)
                    .transition(.scale.combined(with: .opacity))
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(bodyText(note))
                    .font(.system(size: 13.5))
                    .foregroundStyle(note.isMine ? .white : Color.poolInk)
                    .lineSpacing(2)
                    .multilineTextAlignment(.leading)

                Text(note.at.formatted(date: .omitted, time: .shortened))
                    .font(.system(size: 9.5).monospacedDigit())
                    .foregroundStyle(note.isMine ? Color.white.opacity(0.58) : Color.poolInk3.opacity(0.78))
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(note.isMine ? Color.poolAccent : Color.poolCard)
            .clipShape(BubbleShape(mine: note.isMine))
            .overlay {
                if !note.isMine {
                    BubbleShape(mine: false)
                        .stroke(Color.poolLine, lineWidth: 0.5)
                }
            }
            .frame(maxWidth: 300, alignment: note.isMine ? .trailing : .leading)

            if !note.isMine { Spacer(minLength: selecting ? 24 : 44) }
        }
        .contentShape(Rectangle())
    }

    private var selectionHeader: some View {
        HStack(spacing: 8) {
            Button(PoolL("取消")) { endSelection() }
                .foregroundStyle(Color.poolInk2)

            Spacer(minLength: 8)

            Text(selection.isEmpty ? "选择消息" : "已选 \(selection.count) 条")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Color.poolInk)

            Spacer(minLength: 8)

            Button(selection.count == visibleMessages.count ? "取消全选" : "全选") {
                if selection.count == visibleMessages.count {
                    selection.removeAll()
                } else {
                    selection = Set(visibleMessages.map(\.id))
                }
            }
            .foregroundStyle(Color.poolAccent)
        }
        .font(.system(size: 12.5))
        .padding(.horizontal, 16)
        .frame(height: 40)
        .background(Color.poolSelected)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.poolLine)
                .frame(height: 0.5)
        }
    }

    private var selectionActions: some View {
        HStack(spacing: 0) {
            selectionAction(title: "复制", icon: "doc.on.doc") {
                let notes = visibleMessages.filter { selection.contains($0.id) }
                copyToPasteboard(notes)
                endSelection()
            }

            Rectangle()
                .fill(Color.poolLine)
                .frame(width: 0.5, height: 24)

            selectionAction(title: "删除", icon: "trash", destructive: true) {
                model.removeMessages(ids: selection)
                endSelection()
            }
        }
        .frame(height: 54)
        .background(Color.poolSelected)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color.poolLine)
                .frame(height: 0.5)
        }
    }

    private func selectionAction(
        title: String,
        icon: String,
        destructive: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .medium))
                Text(PoolL(title))
                    .font(.system(size: 10.5))
            }
            .foregroundStyle(destructive ? Color.poolRed : Color.poolInk)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(selection.isEmpty)
        .opacity(selection.isEmpty ? 0.35 : 1)
    }

    private func bodyText(_ note: PoolNote) -> String {
        note.body.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func copyToPasteboard(_ notes: [PoolNote]) {
        guard !notes.isEmpty else { return }
        UIPasteboard.general.string = notes.map(bodyText).joined(separator: "\n")
    }

    private func beginSelection(with id: String) {
        isComposing = false
        showEmojiPanel = false
        withAnimation(.easeOut(duration: 0.16)) {
            selecting = true
            selection = [id]
        }
    }

    private func toggleSelection(_ id: String) {
        if selection.contains(id) {
            selection.remove(id)
        } else {
            selection.insert(id)
        }
    }

    private func endSelection() {
        withAnimation(.easeOut(duration: 0.16)) {
            selecting = false
            selection.removeAll()
        }
    }

    private func sendDraft() {
        let trimmed = draft.replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
            .trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else {
            draft = ""
            return
        }
        model.sendMessage(trimmed, to: peer)
        draft = ""
    }

    private var composer: some View {
        VStack(spacing: 6) {
            Text(peer.isOnline
                 ? "消息只在你和这台设备之间传输。"
                 : "这台设备当前离线，消息会在它回网后补发。")
                .font(.system(size: 10.5))
                .foregroundStyle(Color(poolHex: 0x5F5F67))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 2)

            HStack(alignment: .bottom, spacing: 8) {
                TextField("发给 \(model.shortName(peer.name))…", text: $draft)
                    .focused($isComposing)
                    .submitLabel(.send)
                    .onSubmit(sendDraft)
                    .onChange(of: draft) { _, value in
                        if value.contains(where: \.isNewline) {
                            draft = value
                                .replacingOccurrences(of: "\r", with: "")
                                .replacingOccurrences(of: "\n", with: "")
                        }
                    }
                    .font(.system(size: 14))
                    .foregroundStyle(Color.poolInk)
                    .lineLimit(1)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 36)
                    .background(Color.poolCard)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(Color.poolLine, lineWidth: 0.5)
                    )

                composerCircle(
                    icon: "face.smiling",
                    tint: showEmojiPanel ? Color.poolAccent : Color.poolInk2
                ) {
                    withAnimation(.easeOut(duration: 0.16)) {
                        showEmojiPanel.toggle()
                    }
                }
            }

            if showEmojiPanel {
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(Self.quickEmojis, id: \.self) { emoji in
                            Button {
                                draft.append(emoji)
                            } label: {
                                Text(emoji)
                                    .font(.system(size: 23))
                                    .frame(width: 36, height: 36)
                                    .background(Color.poolCard)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 2)
                }
                .scrollIndicators(.hidden)
                .frame(height: 40)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .background(Color.poolSelected)
    }

    private func composerCircle(
        icon: String,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 36, height: 36)
                .background(Circle().fill(Color.poolCard))
                .overlay(Circle().stroke(Color.poolLine, lineWidth: 0.5))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }
}

private struct BubbleShape: Shape {
    let mine: Bool

    func path(in rect: CGRect) -> Path {
        let corners = RectangleCornerRadii(
            topLeading: 15,
            bottomLeading: mine ? 15 : 5,
            bottomTrailing: mine ? 5 : 15,
            topTrailing: 15
        )
        return Path(roundedRect: rect, cornerRadii: corners, style: .continuous)
    }
}
