import SwiftUI
import LeogotoPoolKit

struct PoolMessagesView: View {
    @EnvironmentObject private var model: PoolAppModel
    @State private var draft = ""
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
                        ScrollView {
                            VStack(spacing: 10) {
                                ForEach(model.messages) { note in
                                    noteBubble(note)
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                        }
                    }

                    composer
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
        }
    }

    private func noteBubble(_ note: PoolNote) -> some View {
        HStack {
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
