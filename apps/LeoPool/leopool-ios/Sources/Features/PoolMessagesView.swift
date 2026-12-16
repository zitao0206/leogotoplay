import SwiftUI
import LeogotoPoolKit

struct PoolMessagesView: View {
    @EnvironmentObject private var model: PoolAppModel
    @State private var draft = ""
    /// 多选删除：进选择态后气泡前面出现勾，底部换成删除条。
    @State private var selecting = false
    @State private var selection: Set<String> = []
    /// 发完/点空白就收键盘，别让键盘一直压着消息列表。
    @FocusState private var isComposing: Bool

    var body: some View {
        NavigationStack {
            ZStack {
                Color.poolBg.ignoresSafeArea()

                VStack(spacing: 0) {
                    if model.messages.isEmpty {
                        Spacer()
                        PoolEmptyHint(
                            icon: "bubble.left.and.bubble.right",
                            title: "还没有消息",
                            detail: "配对之后，可以给对方的设备留一句话"
                        )
                        Spacer()
                    } else {
                        ScrollViewReader { proxy in
                            ScrollView {
                                VStack(spacing: 10) {
                                    ForEach(model.messages) { note in
                                        noteBubble(note)
                                            .id(note.id)
                                    }
                                    Color.clear.frame(height: 1).id(Self.bottomAnchor)
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 12)
                            }
                            .onAppear { scrollToLatest(proxy, animated: false) }
                            .onChange(of: model.messages.count) { _ in
                                scrollToLatest(proxy, animated: true)
                            }
                        }
                    }

                    if selecting {
                        deleteBar
                    } else {
                        composer
                    }
                }
            }
            .scrollDismissesKeyboard(.immediately)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { isComposing = false }
                        .font(.system(size: 15, weight: .medium))
                }
            }
            .task { model.refreshMessages() }
            .navigationTitle("消息")
            .navigationBarTitleDisplayMode(.large)
            .toolbarBackground(Color.poolBg, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if !model.messages.isEmpty {
                        Button(selecting ? "取消" : "选择") {
                            selecting.toggle()
                            selection.removeAll()
                            isComposing = false
                        }
                        .font(.system(size: 15))
                    }
                }
            }
        }
    }

    private static let bottomAnchor = "leopool.note.bottom"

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

    /// 选择态下点气泡＝勾选，不弹键盘、不滚动。
    @ViewBuilder
    private var deleteBar: some View {
        HStack(spacing: 12) {
            Text(selection.isEmpty ? "点消息选中" : "已选 \(selection.count) 条")
                .font(.system(size: 14))
                .foregroundStyle(Color.poolInk2)
            Spacer()
            Button("全选") {
                selection = Set(model.messages.map(\.id))
            }
            .font(.system(size: 14))
            Button("删除 \(selection.count)") {
                model.removeMessages(ids: selection)
                selection.removeAll()
                selecting = false
            }
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(selection.isEmpty ? Color.poolInk3 : Color.poolRed)
            .disabled(selection.isEmpty)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .background(Color.poolBg)
    }

    private func noteBubble(_ note: PoolNote) -> some View {
        HStack {
            if selecting {
                Image(systemName: selection.contains(note.id) ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20))
                    .foregroundStyle(selection.contains(note.id) ? Color.poolAccent : Color.poolInk3)
            }
            if note.isMine { Spacer(minLength: 44) }
            VStack(alignment: note.isMine ? .trailing : .leading, spacing: 4) {
                Text(note.body)
                    .font(.system(size: 14))
                    .foregroundStyle(note.isMine ? .white : Color.poolInk)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 9)
                    .background(note.isMine ? Color.poolAccent : Color.poolCard)
                    .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                Text(note.at.formatted(date: .omitted, time: .shortened))
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.poolInk3)
            }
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

    private func sendDraft() {
        model.sendMessage(draft)
        draft = ""
        isComposing = false
    }

    private var composer: some View {
        HStack(spacing: 9) {
            TextField("留一句话", text: $draft)
                .focused($isComposing)
                .submitLabel(.send)
                .onSubmit(sendDraft)
                .font(.system(size: 14))
                .padding(.horizontal, 13)
                .padding(.vertical, 10)
                .background(Color.poolCard)
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))

            Button(action: sendDraft) {
                Image(systemName: "arrow.up")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background(draft.isEmpty ? Color.poolInk3 : Color.poolAccent)
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 10)
        .background(Color.poolBg)
    }
}
