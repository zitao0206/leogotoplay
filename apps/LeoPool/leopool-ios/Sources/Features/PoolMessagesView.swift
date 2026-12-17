import SwiftUI
import LeogotoPoolKit

struct PoolMessagesView: View {
    @EnvironmentObject private var model: PoolAppModel
    @State private var openedPeerID: String?
    @State private var draft = ""
    @State private var selecting = false
    @State private var selection: Set<String> = []
    @State private var showPairing = false
    @FocusState private var isComposing: Bool

    private var chatPeer: PoolPeer? {
        guard let openedPeerID else { return nil }
        return model.devices.first { $0.id == openedPeerID }
    }

    private var peer: PoolPeer? { chatPeer }
    private var visibleMessages: [PoolNote] { model.messages(for: peer) }

    var body: some View {
        ZStack {
            Color.poolBg.ignoresSafeArea()

            VStack(spacing: 0) {
                if let peer = chatPeer {
                    chatHeader(peer)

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
                            .id(peer.id)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }

                    if selecting {
                        deleteBar
                    } else {
                        composer(peer)
                    }
                } else {
                    deviceListView
                }
            }
        }
        .scrollDismissesKeyboard(.immediately)
        .task { model.refreshMessages() }
        .onChange(of: peer?.id) { _, _ in
            selecting = false
            selection.removeAll()
            isComposing = false
        }
        .onChange(of: visibleMessages.count) { _, _ in
            guard let peer = chatPeer else { return }
            model.markMessagesRead(for: peer)
        }
        .onChange(of: model.devices.map(\.id)) { _, ids in
            if let openedPeerID, !ids.contains(openedPeerID) {
                closeChat()
            }
        }
        .sheet(isPresented: $showPairing) {
            PoolPairingFlowSheet()
                .environmentObject(model)
                .presentationDetents([.fraction(0.47)])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(22)
                .presentationBackground(Color.poolSheet)
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完成") { isComposing = false }
                    .font(.system(size: 15, weight: .medium))
            }
        }
    }

    // MARK: - 设备一览

    private var deviceListView: some View {
        VStack(spacing: 0) {
            PoolTopBar(title: "消息") {
                if !model.devices.isEmpty {
                    PoolOnlineBadge(count: model.devices.filter(\.isOnline).count)
                }
            }

            if model.devices.isEmpty {
                Spacer(minLength: 0)
                PoolEmptyState(
                    icon: "bubble.left",
                    title: "还没有可对话的设备",
                    detail: "先配对一台 Mac、iPhone 或 iPad，消息会按设备分开存放。",
                    actionTitle: "配对新设备",
                    action: { showPairing = true }
                )
                Spacer(minLength: 0)
            } else {
                ScrollView {
                    VStack(spacing: 10) {
                        HStack(alignment: .firstTextBaseline) {
                            Text("设备")
                                .font(.system(size: 10, weight: .semibold))
                                .tracking(0.45)
                                .foregroundStyle(Color(poolHex: 0x6F6F78))
                            Spacer(minLength: 0)
                            Text("\(model.devices.count) 台已配对")
                                .font(.system(size: 10.5))
                                .foregroundStyle(Color.poolInk3)
                        }
                        .padding(.horizontal, 4)
                        .padding(.top, 2)

                        ForEach(model.devices) { device in
                            deviceRow(device)
                        }

                        Text("消息按设备分开保存；点一台设备进入它自己的对话。")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Color(poolHex: 0x5F5F67))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 3)
                            .padding(.horizontal, 4)
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .padding(.bottom, 20)
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    private func deviceRow(_ device: PoolPeer) -> some View {
        let notes = model.messages(for: device)
        let last = notes.last
        let unread = model.unreadMessageCount(for: device)
        let preview: String = {
            guard let last else {
                return device.isOnline ? "在线 · 还没有消息" : "离线 · 还没有消息"
            }
            let body = last.body.replacingOccurrences(of: "\n", with: " ")
            return (last.isMine ? "我：" : "") + body
        }()

        return Button {
            withAnimation(.easeOut(duration: 0.18)) {
                openedPeerID = device.id
                model.selectMessagePeer(device)
            }
            selecting = false
            selection.removeAll()
            isComposing = false
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(device.isOnline
                              ? Color.poolAccent.opacity(0.15)
                              : Color(poolHex: 0x26272E))
                    Image(systemName: deviceIcon(device.name))
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(device.isOnline ? Color.poolAccent : Color.poolInk3)
                }
                .frame(width: 44, height: 44)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(model.shortName(device.name))
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundStyle(Color.poolInk)
                            .lineLimit(1)
                        PoolStatusDot(online: device.isOnline)
                    }

                    Text(preview)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.poolInk3)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                VStack(alignment: .trailing, spacing: 6) {
                    if let last {
                        Text(last.at.formatted(date: .omitted, time: .shortened))
                            .font(.system(size: 9.5).monospacedDigit())
                            .foregroundStyle(Color.poolInk3)
                    }
                    if unread > 0 {
                        unreadBadge(unread)
                    }
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 70)
            .background(Color.poolCard)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color.poolLine, lineWidth: 0.5)
            )
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func unreadBadge(_ count: Int) -> some View {
        Text(count > 9 ? "9+" : "\(count)")
            .font(.system(size: 9.5, weight: .bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 4.5)
            .frame(minWidth: 16, minHeight: 16)
            .background(Color.poolAccent)
            .clipShape(Capsule())
    }

    private func chatHeader(_ peer: PoolPeer) -> some View {
        HStack(spacing: 8) {
            Button {
                closeChat()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.poolInk)
                    .frame(width: 32, height: 32)
                    .background(Color.poolCard)
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("返回设备列表")

            VStack(alignment: .leading, spacing: 2) {
                Text(model.shortName(peer.name))
                    .font(.system(size: 15.5, weight: .semibold))
                    .foregroundStyle(Color.poolInk)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    PoolStatusDot(online: peer.isOnline)
                    Text(peer.isOnline ? "在线 · 只和这台设备对话" : "离线 · 消息会排队")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.poolInk3)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 6)

            if !visibleMessages.isEmpty {
                Button(selecting ? "取消" : "选择") {
                    selecting.toggle()
                    selection.removeAll()
                    isComposing = false
                }
                .font(.system(size: 13))
                .foregroundStyle(selecting ? Color.poolInk2 : Color.poolAccent)
            }
        }
        .frame(height: 46)
        .padding(.horizontal, 16)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.poolLine).frame(height: 0.5)
        }
    }

    private func closeChat() {
        openedPeerID = nil
        selecting = false
        selection.removeAll()
        isComposing = false
    }

    private func deviceIcon(_ name: String) -> String {
        let lower = name.lowercased()
        if lower.contains("ipad") { return "ipad" }
        if lower.contains("mac") || lower.contains("book") || lower.contains("imac") {
            return "laptopcomputer"
        }
        return "iphone"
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
                .padding(.horizontal, 20)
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
        }
    }

    private func scheduleScrollToLatest(_ proxy: ScrollViewProxy, animated: Bool) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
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
            if selecting {
                Image(systemName: selection.contains(note.id) ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20))
                    .foregroundStyle(selection.contains(note.id) ? Color.poolAccent : Color.poolInk3)
            }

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
            .frame(maxWidth: 290, alignment: note.isMine ? .trailing : .leading)

            if !note.isMine { Spacer(minLength: 44) }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            guard selecting else { return }
            if selection.contains(note.id) {
                selection.remove(note.id)
            } else {
                selection.insert(note.id)
            }
        }
    }

    private var deleteBar: some View {
        HStack(spacing: 12) {
            Text(selection.isEmpty ? "点消息选中" : "已选 \(selection.count) 条")
                .font(.system(size: 13))
                .foregroundStyle(Color.poolInk2)
            Spacer()
            Button("全选") {
                selection = Set(visibleMessages.map(\.id))
            }
            .font(.system(size: 13))
            .foregroundStyle(Color.poolInk2)

            Button("删除") {
                model.removeMessages(ids: selection)
                selection.removeAll()
                selecting = false
            }
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(selection.isEmpty ? Color.poolInk3 : Color.poolRed)
            .disabled(selection.isEmpty)
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .background(Color.poolBg)
        .overlay(alignment: .top) {
            Rectangle().fill(Color.poolLine).frame(height: 0.5)
        }
    }

    private func sendDraft() {
        guard let peer else { return }
        model.sendMessage(draft, to: peer)
        draft = ""
        isComposing = false
    }

    private func composer(_ peer: PoolPeer) -> some View {
        VStack(spacing: 7) {
            HStack(spacing: 8) {
                TextField("发给 \(model.shortName(peer.name))…", text: $draft)
                    .focused($isComposing)
                    .submitLabel(.send)
                    .onSubmit(sendDraft)
                    .font(.system(size: 14))
                    .foregroundStyle(Color.poolInk)
                    .padding(.leading, 14)
                    .padding(.vertical, 7)

                Button(action: sendDraft) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(canSend ? .white : Color(poolHex: 0x6B6B74))
                        .frame(width: 32, height: 32)
                        .background(canSend ? Color.poolAccent : Color(poolHex: 0x31323A))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
                .padding(.trailing, 6)
            }
            .background(Color.poolCard)
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .stroke(Color.poolLine, lineWidth: 0.5)
            )

            Text(peer.isOnline
                 ? "消息只在你和这台设备之间传输。"
                 : "这台设备当前离线，消息会在它回网后补发。")
                .font(.system(size: 10.5))
                .foregroundStyle(Color(poolHex: 0x5F5F67))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 2)
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .background(
            LinearGradient(
                colors: [Color.poolBg.opacity(0), Color.poolBg],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    private var canSend: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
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
