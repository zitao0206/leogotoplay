import SwiftUI
import LeogotoMemoKit

struct ReviewPage: View {
    @EnvironmentObject private var store: MemoStore
    @State private var session: Session?
    @State private var needsKey = false
    @State private var confirmAI = false

    var body: some View {
        let queue = store.queue
        ScrollView {
            VStack(spacing: 16) {
                VStack(spacing: 13) {
                    HStack {
                        statistic("\(queue.due.count)", T("待复习"))
                        statistic("\(queue.reviewed)", T("已复习"))
                        statistic("\(Int((queue.progress * 100).rounded()))%", T("今日进度"))
                    }
                    ProgressView(value: queue.progress).progressViewStyle(.linear)
                }.padding(18).memoPanel(16)
                HStack(spacing: 12) {
                    Button(T("直接开始")) { session = Session(cards: queue.cards) }.primaryAction()
                    Button {
                        if store.profile == nil { needsKey = true } else { confirmAI = true }
                    } label: {
                        Label(T("AI协助"), systemImage: "sparkles")
                    }.primaryAction()
                }.disabled(queue.cards.isEmpty)
                HStack {
                    Text(T("今日到期"))
                    Spacer()
                    Text(String(format: T("%d 条"), queue.due.count))
                }.foregroundStyle(.secondary).padding(.top, 10)
                if queue.due.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "checkmark.circle").font(.largeTitle).foregroundStyle(.green)
                        Text(T("今天的复习已完成")).font(.headline)
                        if !queue.fresh.isEmpty {
                            Text(String(format: T("还可以学习 %d 条新素材"), queue.fresh.count))
                        } else {
                            Button(T("前往资料库")) { store.section = .library }
                        }
                    }.padding(40).frame(maxWidth: .infinity).memoPanel()
                } else {
                    LazyVStack(spacing: 8) {
                        ForEach(queue.due) { card in
                            Button { session = Session(cards: [card]) } label: {
                                HStack(spacing: 12) {
                                    Text(card.title).font(.system(size: 14, weight: .medium)).lineLimit(1)
                                    Spacer()
                                    Text(card.kind.label).memoBadge(card.kind.color)
                                    Text(T("文本")).memoBadge(.gray)
                                    Circle().fill(card.recall?.color ?? .orange).frame(width: 7, height: 7)
                                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 14).frame(height: 46).memoPanel(11).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }.padding(24)
        }
        .sheet(item: $session) { ReviewSession(session: $0) }
        .alert(T("请先配置云端 Key"), isPresented: $needsKey) {
            Button(T("模型配置")) { store.showModel = true }
            Button(T("取消"), role: .cancel) {}
        }
        .alert(T("AI协助"), isPresented: $confirmAI) {
            Button(T("开始")) { session = Session(cards: queue.cards, assisted: true) }
            Button(T("取消"), role: .cancel) {}
        } message: {
            Text(T("每张卡的原文会发送至你配置的模型生成提示，可能产生费用。"))
        }
    }

    private func statistic(_ number: String, _ label: String) -> some View {
        VStack(spacing: 5) {
            Text(number).font(.system(size: 25, weight: .bold, design: .rounded)).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity)
    }
}

private struct Session: Identifiable {
    let id = UUID()
    let cards: [MemoCard]
    var assisted = false
}

private struct ReviewSession: View {
    @EnvironmentObject private var store: MemoStore
    @Environment(\.dismiss) private var dismiss
    let session: Session
    @State private var index = 0
    @State private var back = false
    @State private var hint = ""
    @State private var loading = false
    @State private var retry = 0
    @State private var failed = false
    @State private var known = 0
    @State private var unsure = 0
    @State private var missed = 0

    var body: some View {
        VStack(spacing: 20) {
            if session.cards.indices.contains(index) {
                let card = session.cards[index]
                SheetHeader(String(format: T("卡片 %d / %d"), index + 1, session.cards.count))
                ProgressView(value: Double(index), total: Double(session.cards.count))
                face(card)
                if session.assisted {
                    HStack {
                        Image(systemName: "sparkles").foregroundStyle(MemoTheme.accent)
                        if loading { ProgressView().controlSize(.small) }
                        if failed {
                            Text(T("获取提示失败")).foregroundStyle(.secondary)
                            Button(T("重试")) { retry += 1 }
                        } else {
                            ScrollView { Text(hint).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                        }
                    }.frame(height: 65)
                    .task(id: "\(index)-\(retry)") { await loadHint(card) }
                }
                HStack(spacing: 12) {
                    ForEach(Array(Recall.allCases.enumerated()), id: \.offset) { offset, result in
                        Button { next(card, result) } label: {
                            Text(result.label).font(.headline).foregroundStyle(result.color)
                                .frame(maxWidth: .infinity, minHeight: 42)
                                .background(result.color.opacity(0.13), in: RoundedRectangle(cornerRadius: 10))
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).keyboardShortcut(KeyEquivalent(Character(String(offset + 1))), modifiers: [])
                    }
                }
            } else {
                VStack(spacing: 18) {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 52)).foregroundStyle(.green)
                    Text(T("本轮完成")).font(.title.bold())
                    Text(String(format: T("共 %d 张卡片 · 按算法重新排期"), session.cards.count))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 22) {
                        finishStat(known, Recall.known.label, Recall.known.color)
                        finishStat(unsure, Recall.unsure.label, Recall.unsure.color)
                        finishStat(missed, Recall.missed.label, Recall.missed.color)
                    }
                    HStack(spacing: 12) {
                        Button(T("返回首页")) { dismiss() }
                        Button(T("再来一轮")) { restart() }.primaryAction()
                    }
                }
            }
        }.padding(28).frame(width: 655, height: 510).background(MemoTheme.canvas)
    }

    private func face(_ card: MemoCard) -> some View {
        let memo = (card.memo ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let backText: String = {
            guard back else { return card.front }
            if !memo.isEmpty { return memo }
            return card.back.isEmpty ? T("暂无记忆要点") : card.back
        }()
        return VStack(alignment: .leading, spacing: 10) {
            Text(card.recall?.label ?? T("新条目")).memoBadge(card.recall?.color ?? .blue)
            ScrollView {
                Text(backText)
                    .font(.system(size: card.kind == .word ? 27 : 17, weight: .medium))
                    .multilineTextAlignment(.leading).lineSpacing(5)
                    .frame(maxWidth: .infinity, minHeight: 138, alignment: .leading).padding(.horizontal)
            }
            Text(back ? T("轻点返回原文") : T("轻点翻面查看记忆要点")).foregroundStyle(.secondary)
        }
        .padding(18).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .memoPanel(16).contentShape(Rectangle()).onTapGesture { back.toggle() }
        .accessibilityAddTraits(.isButton).accessibilityAction { back.toggle() }
        .background(Button("") { back.toggle() }.keyboardShortcut(.space, modifiers: []).opacity(0))
    }

    private func next(_ card: MemoCard, _ result: Recall) {
        var scored = false
        guard store.edit({ scored = $0.grade(card.id, result) }), scored else { dismiss(); return }
        switch result {
        case .known: known += 1
        case .unsure: unsure += 1
        case .missed: missed += 1
        }
        back = false
        hint = ""
        failed = false
        index += 1
    }

    private func restart() {
        index = 0
        back = false
        hint = ""
        failed = false
        known = 0
        unsure = 0
        missed = 0
    }

    private func finishStat(_ value: Int, _ label: String, _ color: Color) -> some View {
        VStack(spacing: 5) {
            Text("\(value)").font(.title2.bold().monospacedDigit())
            Text(label).font(.caption).foregroundStyle(color)
        }.frame(minWidth: 80).padding(12).memoPanel(12)
    }

    private func loadHint(_ card: MemoCard) async {
        loading = true
        failed = false
        do {
            let value = try await store.hint(for: card)
            guard !Task.isCancelled else { return }
            hint = value
        } catch {
            guard !Task.isCancelled else { return }
            failed = true
        }
        loading = false
    }
}
