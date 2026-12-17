import SwiftUI
import LeogotoPoolKit

struct PoolMessagesView: View {
    @EnvironmentObject private var model: PoolAppModel
    @State private var draft = ""
    @State private var selecting = false
    @State private var selection: Set<String> = []
    @FocusState private var isComposing: Bool

    var body: some View {
        ZStack {
            Color.poolBg.ignoresSafeArea()

            VStack(spacing: 0) {
                PoolTopBar(title: "消息") {
                    if !model.messages.isEmpty {
                        Button(selecting ? "取消" : "选择") {
                            selecting.toggle()
                            selection.removeAll()
                            isComposing = false
                        }
                        .font(.system(size: 13))
                        .foregroundStyle(selecting ? Color.poolInk2 : Color.poolAccent)
                    }
                }

                if model.messages.isEmpty {
                    Spacer(minLength: 0)
                    PoolEmptyState(
                        icon: "bubble.left",
                        title: "还没有消息",
                        detail: "配对之后，可以给对方的设备留一句话。"
                    )
                    Spacer(minLength: 0)
                } else {
                    thread
                }

                if selecting {
                    deleteBar
                } else {
                    composer
                }
            }
        }
        .scrollDismissesKeyboard(.immediately)
        .task { model.refreshMessages() }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完成") { isComposing = false }
                    .font(.system(size: 15, weight: .medium))
            }
        }
    }

    private static let bottomAnchor = "leopool.note.bottom"

    private var thread: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 10) {
                    if let first = model.messages.first {
                        Text(dayLabel(first.at))
                            .font(.system(size: 10.5))
                            .foregroundStyle(Color.poolInk3)
                            .padding(.top, 2)
                            .padding(.bottom, 4)
                    }

                    ForEach(model.messages) { note in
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
            .onAppear { scrollToLatest(proxy, animated: false) }
            .onChange(of: model.messages.count) { _, _ in
                scrollToLatest(proxy, animated: true)
            }
        }
    }

    private func scrollToLatest(_ proxy: ScrollViewProxy, animated: Bool) {
        guard let last = model.messages.last else { return }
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
                selection = Set(model.messages.map(\.id))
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
        model.sendMessage(draft)
        draft = ""
        isComposing = false
    }

    private var composer: some View {
        VStack(spacing: 7) {
            HStack(spacing: 8) {
                TextField("输入消息", text: $draft)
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

            Text("消息只在你配对的设备之间传输。")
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
