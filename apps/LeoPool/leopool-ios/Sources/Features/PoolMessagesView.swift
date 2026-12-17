import SwiftUI
import LeogotoPoolKit

/// Pool 第三栏 Message：只显示当前设备的对话。
///
/// 设备由 Pool 顶部的设备栏决定，这里不再做第二套设备列表。
/// 发送、未读、已读都跟着 `peer` 走。
struct PoolMessageThreadView: View {
    @EnvironmentObject private var model: PoolAppModel
    let peer: PoolPeer
    let onAddFiles: () -> Void

    @State private var draft = ""
    @State private var showEmojiPanel = false
    @FocusState private var isComposing: Bool

    init(peer: PoolPeer, onAddFiles: @escaping () -> Void = {}) {
        self.peer = peer
        self.onAddFiles = onAddFiles
    }

    private var visibleMessages: [PoolNote] { model.messages(for: peer) }

    private static let quickEmojis = [
        "😀", "😄", "😁", "😂", "😊", "😍", "😘", "😎",
        "🤔", "😅", "😭", "😡", "👍", "👏", "🙏", "💪",
        "🎉", "❤️", "🔥", "✨", "✅", "👌", "🤝", "🚀",
    ]

    var body: some View {
        VStack(spacing: 0) {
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
            composer
        }
        .background(Color.poolSelected)
        .scrollDismissesKeyboard(.immediately)
        .onAppear {
            model.refreshMessages()
            model.markMessagesRead(for: peer)
        }
        .onChange(of: peer.id) { _, _ in
            isComposing = false
            model.markMessagesRead(for: peer)
        }
        .onChange(of: visibleMessages.count) { _, _ in
            model.markMessagesRead(for: peer)
        }
        .onChange(of: isComposing) { _, focused in
            if focused { showEmojiPanel = false }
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
                        noteBubble(note)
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

    private func noteBubble(_ note: PoolNote) -> some View {
        HStack(alignment: .bottom, spacing: 8) {
            if note.isMine { Spacer(minLength: 44) }

            VStack(alignment: .leading, spacing: 4) {
                Text(note.body)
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

            if !note.isMine { Spacer(minLength: 44) }
        }
    }

    private func sendDraft() {
        model.sendMessage(draft, to: peer)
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
                composerCircle(icon: "waveform", tint: Color.poolInk2) {
                    model.toast = "语音输入暂未开放"
                }

                TextField("发给 \(model.shortName(peer.name))…", text: $draft)
                    .focused($isComposing)
                    .submitLabel(.send)
                    .onSubmit(sendDraft)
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

                composerCircle(icon: "plus", tint: Color.poolInk2) {
                    isComposing = false
                    showEmojiPanel = false
                    onAddFiles()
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
