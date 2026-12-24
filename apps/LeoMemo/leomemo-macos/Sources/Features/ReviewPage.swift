import AppKit
import SwiftUI
import AVFoundation
import LeogotoMemoKit

struct ReviewPage: View {
    @EnvironmentObject private var store: MemoStore
    @State private var session: Session?
    @State private var addingItem = false
    @State private var needsKey = false
    @State private var confirmAI = false
    @State private var pendingPractice: Session?
    @State private var cardList: CardList?
    @AppStorage("memo.review.mode.v1") private var reviewModeRaw = ReviewMode.smart.rawValue
    private var reviewMode: ReviewMode {
        get { ReviewMode(rawValue: reviewModeRaw) ?? .smart }
        set { reviewModeRaw = newValue.rawValue }
    }

    var body: some View {
        let queue = store.queue
        let done = queue.reviewed + queue.learned
        let total = done + queue.due.count + queue.fresh.count
        ScrollView {
            VStack(spacing: 16) {
                headerRow
                if store.library.cards.isEmpty {
                    emptyPanel
                } else {
                    mainPanel(queue: queue, done: done, total: total)
                    bottomCards(queue: queue)
                }
            }.padding(24)
        }
        .background(ReviewSheetPresenter(session: $session, store: store))
        .sheet(item: $cardList) { list in
            CardListSheet(list: list)
        }
        .sheet(isPresented: $addingItem, onDismiss: {
            if let round = store.library.freeReview() { begin(Session(round, mode: reviewMode)) }
        }) {
            CardEditor(card: nil, defaultBook: store.library.books.first).allowsAppTermination()
        }
        .alert(T("AI 选词"), isPresented: Binding(
            get: { pendingPractice != nil }, set: { if !$0 { pendingPractice = nil } }
        ), presenting: pendingPractice) { pending in
            Button(T("AI 选词")) { session = pending }
            Button(T("本机随机")) {
                var local = pending
                local.spellingProfile = nil
                session = local
            }
            Button(T("取消"), role: .cancel) {}
        } message: { _ in
            Text(T("拼写模式会把当前条目的原文和候选题发送到所选模型，可能产生费用。"))
        }
        .alert(T("请先选择模型"), isPresented: $needsKey) {
            Button(T("模型配置")) { store.showModel = true }
            Button(T("取消"), role: .cancel) {}
        }
        .dialogAllowsAppTermination()
        .alert(T("AI协助"), isPresented: $confirmAI) {
            Button(T("开始")) { session = Session(cards: queue.cards, assisted: true) }
            Button(T("取消"), role: .cancel) {}
        } message: {
            Text(store.profile?.isFileModel == true ? T("将在本机生成提示，卡片原文不会上传。") :
                 T("每张卡的原文会发送至你配置的模型生成提示，可能产生费用。"))
        }
        .dialogAllowsAppTermination()
    }

    private func begin(_ next: Session) {
        var practice = next
        if next.mode == .cloze || next.mode == .smart, let profile = store.profile,
           next.cards.contains(where: { next.mode.resolved(for: $0, in: store.library.plan) == .cloze }) {
            practice.spellingProfile = profile
            if !profile.isFileModel {
                pendingPractice = practice
                return
            }
        }
        session = practice
    }

    private var freeReviewButton: some View {
        FreeReviewButton { round in
            if let round { begin(Session(round, mode: reviewMode)) }
            else { addingItem = true }
        }
    }

    private var headerRow: some View {
        HStack {
            Text(T("今日学习")).font(.system(size: 28, weight: .bold))
            Spacer()
            HStack(spacing: 8) {
                Image(systemName: "calendar")
                Text(dateLabel).foregroundStyle(.secondary)
            }
        }
    }

    private var dateLabel: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh-Hans")
        formatter.dateFormat = "M月d日 EEE"
        return formatter.string(from: store.today)
    }

    private var emptyPanel: some View {
        VStack(spacing: 16) {
            Image(systemName: "rectangle.stack").font(.largeTitle).foregroundStyle(.secondary)
            Text(T("暂无条目")).font(.headline)
            freeReviewButton
            Button(T("前往资料库")) { store.section = .library }
        }.padding(32).frame(maxWidth: .infinity).memoPanel(16)
    }

    private func mainPanel(queue: StudyQueue, done: Int, total: Int) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 0) {
                ringView(progress: queue.progress)
                Spacer()
                statColumn("\(queue.due.count)", T("待复习")) {
                    cardList = CardList(title: T("待复习"), cards: queue.due)
                }
                vDivider
                statColumn("\(queue.fresh.count)", T("待学习")) {
                    cardList = CardList(title: T("待学习"), cards: queue.fresh)
                }
                vDivider
                statColumn("\(done) / \(total)", T("已完成"))
            }
            .padding(.horizontal, 20).padding(.vertical, 22)
            Divider()
            HStack {
                modeMenu
                Spacer()
                startButton
            }.padding(20)
        }.memoPanel(16)
    }

    private func bottomCards(queue: StudyQueue) -> some View {
        HStack(spacing: 16) {
            freeReviewButton
            outlineCard(title: T("AI协助"), systemImage: "sparkles", disabled: queue.cards.isEmpty) {
                if store.profile == nil { needsKey = true } else { confirmAI = true }
            }
        }
    }

    private func ringView(progress: Double) -> some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.10), lineWidth: 8)
            Circle().trim(from: 0, to: max(0.001, progress))
                .stroke(MemoTheme.accent, lineWidth: 8)
                .rotationEffect(.degrees(-90))
            VStack(spacing: 4) {
                Text(verbatim: "\(Int((progress * 100).rounded()))%")
                    .font(.system(size: 22, weight: .bold, design: .rounded)).monospacedDigit()
                Text(T("今日进度")).font(.caption).foregroundStyle(.secondary)
            }
        }.frame(width: 108, height: 108)
    }

    private func statColumn(_ value: String, _ label: String, action: (() -> Void)? = nil) -> some View {
        let content = VStack(spacing: 6) {
            Text(value).font(.system(size: 26, weight: .bold, design: .rounded)).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity)
        return Group {
            if let action {
                Button(action: action) { content }
                    .buttonStyle(.plain)
                    .contentShape(Rectangle())
            } else {
                content
            }
        }
    }

    private var vDivider: some View {
        Rectangle().fill(Color.white.opacity(0.10)).frame(width: 1, height: 38)
    }

    private func outlineCard(title: String, systemImage: String, disabled: Bool,
                             action: @escaping () -> Void) -> some View {
        Button { action() } label: {
            HStack(spacing: 10) {
                Image(systemName: systemImage).foregroundColor(MemoTheme.accent)
                Text(title).font(.headline)
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.secondary)
            }
            .padding(.horizontal, 18).frame(maxWidth: .infinity, minHeight: 64)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .memoPanel(14)
        .disabled(disabled)
    }

    private var startButton: some View {
        let queue = store.queue
        let completed = queue.isComplete && queue.reviewed + queue.learned > 0
        return Button { begin(Session(cards: queue.cards, mode: reviewMode)) } label: {
            Label(completed ? T("今日已经完成") : T("开始今日任务"),
                  systemImage: completed ? "checkmark.circle.fill" : "play.fill")
        }
        .primaryAction()
        .disabled(queue.cards.isEmpty)
    }

    private var modeMenu: some View {
        Menu {
            modeSection(title: T("默认"), modes: [.smart])
            modeSection(title: "Level 1", modes: [.card])
            modeSection(title: "Level 2", modes: [.cloze])
            modeSection(title: "Level 3", modes: [.dictation])
            modeSection(title: "Level 4", modes: [.zhEn])
        } label: {
            HStack(spacing: 8) {
                Image(systemName: reviewMode.icon).foregroundColor(MemoTheme.accent)
                Text(T("学习模式"))
                + Text(verbatim: " · ")
                + Text(reviewMode.title).foregroundColor(MemoTheme.accent)
                Spacer()
                Image(systemName: "chevron.down").foregroundColor(.secondary)
            }
            .padding(.horizontal, 14).frame(minHeight: 40)
            .background(MemoTheme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(MemoTheme.line))
        }
    }

    @ViewBuilder
    private func modeSection(title: String, modes: [ReviewMode]) -> some View {
        Section {
            ForEach(modes) { mode in
                Button {
                    if mode.enabled { reviewModeRaw = mode.rawValue }
                } label: {
                    Label(mode.title, systemImage: mode.icon)
                    if mode == reviewMode { Image(systemName: "checkmark") }
                }
                .disabled(!mode.enabled)
            }
        } header: {
            Text(title)
        }
    }


}

private extension ReviewMode {
    var title: String {
        switch self {
        case .smart: T("智能模式")
        case .card: T("初学模式")
        case .cloze: T("拼写模式")
        case .zhEn: T("中译英")
        case .enZh: ""
        case .dictation: T("听写模式")
        case .speaking: ""
        }
    }

    var icon: String {
        switch self {
        case .smart: "sparkles"
        case .card: "square.stack.3d.up"
        case .cloze: "pencil"
        case .zhEn: "keyboard"
        case .enZh: "book"
        case .dictation: "waveform"
        case .speaking: "mic"
        }
    }

}

private struct Session {
    var cards: [MemoCard]
    let assisted: Bool
    let freeReview: FreeReview?
    let mode: ReviewMode
    var spellingProfile: ModelProfile?

    init(cards: [MemoCard], assisted: Bool = false, mode: ReviewMode = .card) {
        self.cards = cards
        self.assisted = assisted
        self.mode = mode
        freeReview = nil
    }

    init(_ round: FreeReview, mode: ReviewMode = .card) {
        cards = round.cards
        assisted = false
        freeReview = round
        self.mode = mode
    }

    func gradingMode(for card: MemoCard) -> StudyMode? {
        guard let freeReview else { return .daily }
        return freeReview.gradingMode(for: card.id)
    }
}

private struct CardList: Identifiable {
    let id = UUID()
    let title: String
    let cards: [MemoCard]
}

private struct CardListSheet: View {
    let list: CardList
    @State private var editing: MemoCard?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(list.title).font(.title2.bold())
                Text(String(format: T("%d 条"), list.cards.count))
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark.circle.fill").font(.title2)
                }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .keyboardShortcut(.cancelAction).help(T("关闭"))
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
            Divider().overlay(MemoTheme.line)
            if list.cards.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "rectangle.stack").font(.largeTitle).foregroundStyle(.secondary)
                    Text(T("暂无条目")).font(.headline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(list.cards) { card in
                            Button { editing = card } label: { row(card) }
                                .buttonStyle(.plain)
                                .contentShape(Rectangle())
                        }
                    }
                    .padding(.horizontal, 20).padding(.vertical, 16)
                }
            }
        }
        .frame(minWidth: 480, maxWidth: .infinity, minHeight: 380, maxHeight: .infinity)
        .background(MemoTheme.canvas)
        .sheet(item: $editing) { CardEditor(card: $0, defaultBook: nil).allowsAppTermination() }
    }

    private func row(_ card: MemoCard) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(card.title).font(.system(size: 15, weight: .semibold))
                    .lineLimit(1).truncationMode(.tail)
                if !card.back.isEmpty {
                    Text(card.back).font(.system(size: 12))
                        .foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 12)
            Text(card.kind.label).memoBadge(card.kind.color)
        }
        .padding(.horizontal, 18).padding(.vertical, 14)
        .memoPanel(13)
        .contentShape(Rectangle())
    }
}

private struct FreeReviewButton: View {
    @EnvironmentObject private var store: MemoStore
    let start: (FreeReview?) -> Void

    var body: some View {
        Button { start(store.library.freeReview()) } label: {
            HStack(spacing: 10) {
                Image(systemName: "shuffle").foregroundColor(MemoTheme.accent)
                Text(T("自由复习")).font(.headline)
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.secondary)
            }
            .padding(.horizontal, 18).frame(maxWidth: .infinity, minHeight: 64)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .memoPanel(14)
        .disabled(!store.library.cards.isEmpty && store.library.cards.allSatisfy(\.mastered))
        .help(T("全部条目"))
        .contextMenu {
            let cards = store.library.cards.filter { !$0.mastered }
            let ids = Set(cards.map(\.bookID))
            if cards.contains(where: { $0.started == nil }) {
                Button(T("学习新条目")) { start(store.library.freeReview(.newItems)) }
            }
            if cards.contains(where: { $0.started != nil }) {
                Button(T("复习已学条目")) { start(store.library.freeReview(.learnedItems)) }
            }
            if ids.count > 1 {
                Divider()
                Menu(T("素材本")) {
                    ForEach(store.library.books.filter { ids.contains($0.id) }) { book in
                        Button(book.displayTitle) { start(store.library.freeReview(in: book.id)) }
                    }
                }
            }
        }
    }
}

private struct ReviewSession: View {
    @EnvironmentObject private var store: MemoStore
    @State var session: Session
    let close: () -> Void
    @State private var index = 0
    @State private var showNotes = false
    @State private var hint = ""
    @State private var loading = false
    @State private var retry = 0
    @State private var hintError: String?
    @State private var memoDraft = ""
    @State private var turn = UUID()
    private var lastDailyCard: Bool {
        session.freeReview == nil && index == session.cards.count - 1
    }

    var body: some View {
        GeometryReader { geometry in
            content(compact: geometry.size.height < 600)
                .memoResizeGrips(minimum: ReviewSheetPresenter.minimum)
        }
        .frame(minWidth: ReviewSheetPresenter.minimum.width, maxWidth: .infinity,
               minHeight: ReviewSheetPresenter.minimum.height, maxHeight: .infinity)
        .background(MemoTheme.canvas)
        .ignoresSafeArea()
    }

    @ViewBuilder
    private func content(compact: Bool) -> some View {
        if session.cards.indices.contains(index) {
            let card = session.cards[index]
            let mode = session.mode.resolved(for: card, in: store.library.plan)
            if mode == .card {
                ordinaryCard(card, compact: compact)
            } else {
                PracticeCard(card: card, mode: mode, smart: session.mode == .smart,
                             dailyIndex: session.freeReview == nil ? index : nil,
                             count: session.cards.count, spellingProfile: session.spellingProfile,
                             close: close, next: { proceed(card) }, edited: { syncAfterEditing(card) })
                    .id(turn)
            }
        } else {
            Color.clear.onAppear { close() }
        }
    }

    private func syncAfterEditing(_ card: MemoCard) {
        guard session.cards.indices.contains(index), session.cards[index].id == card.id else { return }
        if let updated = store.library.cards.first(where: { $0.id == card.id }), !updated.mastered {
            session.cards[index] = updated
        } else {
            advance()
        }
    }

    private func ordinaryCard(_ card: MemoCard, compact: Bool) -> some View {
        VStack(spacing: compact ? 12 : 20) {
            if session.freeReview != nil || session.mode == .smart {
                HStack {
                    if session.mode == .smart {
                        Label(T("智能模式") + " · " + ReviewMode.card.title, systemImage: "sparkles")
                    } else {
                        Text(T("自由复习"))
                    }
                    Spacer()
                }.font(.title2.bold())
            }
            face(card, compact: compact)
            if session.assisted {
                HStack {
                    Image(systemName: "sparkles").foregroundStyle(MemoTheme.accent)
                    if loading { ProgressView().controlSize(.small) }
                    if let hintError {
                        Text(hintError).foregroundStyle(.secondary)
                        Button(T("重试")) { retry += 1 }
                    } else {
                        ScrollView { Text(hint).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                    }
                }.frame(height: compact ? 48 : 65)
                .task(id: "\(index)-\(retry)") { await loadHint(card) }
            }
            HStack(spacing: 12) {
                Button { proceed(card, archive: true) } label: {
                    Label(T("移入已掌握"), systemImage: "checkmark.seal")
                }.buttonStyle(CardActionStyle())
                Button { proceed(card) } label: {
                    Label(lastDailyCard ? T("今日已经完成") : T("下一个"),
                          systemImage: lastDailyCard ? "checkmark.circle.fill" : "arrow.right")
                }.buttonStyle(CardActionStyle(tint: MemoTheme.accent)).keyboardShortcut(.defaultAction)
                Button { close() } label: {
                    Label(T("关闭"), systemImage: "xmark")
                }.buttonStyle(CardActionStyle()).keyboardShortcut(.cancelAction)
            }
        }
        .padding(.top, compact ? 17 : 21)
        .padding(.horizontal, compact ? 20 : 28)
        .padding(.bottom, compact ? 20 : 28)
        .onAppear { memoDraft = card.memo ?? "" }
        .onChange(of: turn) { _ in memoDraft = card.memo ?? "" }
    }

    private func face(_ card: MemoCard, compact: Bool) -> some View {
        let definition = card.definition
        let size: CGFloat = card.kind == .word ? 26 : 16
        let book = store.library.books.first { $0.id == card.bookID }
        return VStack(alignment: .leading, spacing: compact ? 9 : 14) {
            HStack(spacing: 12) {
                if let book {
                    Label(book.displayTitle, systemImage: "book.closed")
                        .font(.callout.weight(.medium)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 12)
                CardStudyProgress(card: card, plan: store.library.plan, inline: true,
                                  onSelect: { selectStage($0, for: card) })
            }
            ScrollView {
                VStack(alignment: .leading, spacing: compact ? 6 : 10) {
                    Text(card.front).font(.system(size: size, weight: .medium))
                    if !definition.isEmpty {
                        Text(definition).font(.system(size: 16)).foregroundStyle(.secondary)
                    }
                }
                .lineSpacing(4).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            HStack {
                Label(T("学习笔记"), systemImage: "lightbulb")
                    .font(.headline).foregroundStyle(MemoTheme.accent)
                Spacer()
                Button { showNotes.toggle() } label: {
                    Image(systemName: showNotes ? "eye.slash" : "eye")
                        .frame(width: 30, height: 22).contentShape(Rectangle())
                }
                .buttonStyle(.plain).keyboardShortcut(.space, modifiers: [])
                .help(showNotes ? T("隐藏学习笔记") : T("显示学习笔记"))
                .accessibilityLabel(showNotes ? T("隐藏学习笔记") : T("显示学习笔记"))
            }
            if showNotes {
                TextEditor(text: memoBinding(for: card))
                    .font(.system(size: 16)).lineSpacing(5)
                    .padding(8).memoPanel(9)
                    .frame(minHeight: 72)
            }
        }
        .padding(compact ? 16 : 24).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .memoPanel(16).id(card.id)
    }

    private func memoBinding(for card: MemoCard) -> Binding<String> {
        Binding(get: { memoDraft }, set: { newValue in
            memoDraft = newValue
            persistMemo(card, newValue)
        })
    }

    private func persistMemo(_ card: MemoCard, _ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let memo = trimmed.isEmpty ? nil : value
        store.edit { lib in
            guard let i = lib.cards.firstIndex(where: { $0.id == card.id }) else { return }
            lib.cards[i].memo = memo
        }
        if let i = session.cards.firstIndex(where: { $0.id == card.id }) {
            session.cards[i].memo = memo
        }
    }

    private func selectStage(_ index: Int, for card: MemoCard) {
        guard store.edit({ library in
            if index == 0 && card.started != nil {
                library.restart(card.id)
            } else {
                library.setStage(card.id, stageIndex: index)
            }
        }), let updated = store.library.cards.first(where: { $0.id == card.id }) else { return }
        if updated.mastered {
            advance()
        } else {
            session.cards[self.index] = updated
        }
    }

    private func proceed(_ card: MemoCard, archive: Bool = false) {
        let mode = session.gradingMode(for: card)
        if mode != nil || archive {
            // Record the actual task before archiving, so a new card consumes
            // a new-item slot and an extra practice never uses either daily limit.
            var recorded = false
            let saved = store.edit { library in
                if let mode { recorded = library.grade(card.id, .known, mode: mode) }
                if archive { library.markMastered(card.id) }
            }
            guard saved, recorded || archive else { close(); return }
        }
        advance()
    }

    private func advance() {
        turn = UUID()
        loading = false
        showNotes = false
        hint = ""
        hintError = nil
        if index + 1 == session.cards.count,
           let nextPass = session.freeReview?.nextPass(in: store.library) {
            var next = Session(nextPass, mode: session.mode)
            next.spellingProfile = session.spellingProfile
            session = next
            index = 0
        } else if index + 1 == session.cards.count {
            close()
        } else {
            index += 1
        }
    }

    private func loadHint(_ card: MemoCard) async {
        loading = true
        hintError = nil
        do {
            let value = try await store.hint(for: card)
            guard !Task.isCancelled else { return }
            hint = value
        } catch {
            guard !Task.isCancelled else { return }
            hintError = store.modelError(error)
        }
        loading = false
    }
}

/// Each presentation owns its task, audio and draft, even on a one-card free-review loop.
private struct PracticeCard: View {
    @EnvironmentObject private var store: MemoStore
    let card: MemoCard
    let mode: ReviewMode
    let smart: Bool
    let dailyIndex: Int?
    let count: Int
    let spellingProfile: ModelProfile?
    let close: () -> Void
    let next: () -> Void
    let edited: () -> Void
    @State private var answer = ""
    @State private var submitted = false
    @State private var showToday = true
    @State private var showHint = false
    @State private var editing: MemoCard?
    @State private var savedMemo: String?
    @State private var masked: String?
    @State private var aiSelected = false
    @State private var translation = ""
    @State private var preparing = false
    @State private var useLocalMask = false
    @StateObject private var speaker = DictationSpeaker()

    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.height < 600
            VStack(spacing: compact ? 12 : 18) {
                header
                panel(card, compact: compact)
                actions(card)
            }
            .padding(.top, compact ? 17 : 21)
            .padding(.horizontal, compact ? 20 : 28)
            .padding(.bottom, compact ? 20 : 28)
        }
        .sheet(item: $editing, onDismiss: { savedMemo = nil; edited() }) { item in
            CardEditor(card: item, defaultBook: store.library.books.first { $0.id == item.bookID })
                .allowsAppTermination()
        }
        .onDisappear { speaker.stop() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label((smart ? T("智能模式") + " · " : "") + mode.title,
                      systemImage: smart ? "sparkles" : mode.icon).font(.title2.bold())
                if let dailyIndex {
                    Text(verbatim: "\(dailyIndex + 1)/\(count)").foregroundStyle(.secondary).monospacedDigit()
                } else {
                    Text(T("自由复习")).foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    speaker.stop()
                    if saveRecord() { close() }
                } label: {
                    Image(systemName: "xmark").frame(width: 30, height: 22).contentShape(Rectangle())
                }.buttonStyle(.plain).keyboardShortcut(.cancelAction).help(T("关闭"))
            }
            if let dailyIndex {
                ProgressView(value: Double(dailyIndex) / Double(max(1, count)))
            }
        }
    }

    @ViewBuilder
    private func prompt(compact: Bool) -> some View {
        switch mode {
        case .cloze:
            VStack(alignment: .leading, spacing: 6) {
                if preparing {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text(T("AI 选词")).font(.caption).foregroundStyle(.secondary)
                        Button(T("本机随机")) {
                            useLocalMask = true
                            masked = SpellingExercise(card: card).fallback
                            preparing = false
                        }
                        .controlSize(.small)
                    }
                } else if let masked {
                    HStack {
                        Text(masked).font(.system(size: card.kind == .word ? 23 : 17, weight: .medium))
                            .lineSpacing(5).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(aiSelected ? T("AI 选词") : T("本机随机")).memoBadge(MemoTheme.accent)
                    }
                }
                let meaning = translation.isEmpty ? card.practiceTranslation : translation
                Text(meaning.isEmpty ? T("暂无译文") : meaning).font(.system(size: 15))
                    .foregroundStyle(.secondary).lineSpacing(4).textSelection(.enabled)
            }
            .task(id: useLocalMask) { if !useLocalMask { await prepareSpelling() } }
        case .dictation:
            VStack(spacing: 8) {
                Button { speaker.toggle(card.front) } label: {
                    Label(speaker.playing ? T("停止朗读") : T("播放英语"),
                          systemImage: speaker.playing ? "stop.fill" : "speaker.wave.2.fill")
                        .font(.headline).padding(.horizontal, 26).frame(height: compact ? 42 : 54)
                        .foregroundStyle(.white)
                        .background(MemoTheme.accent, in: Capsule())
                }.buttonStyle(.plain)
                if speaker.unavailable {
                    Text(T("无法朗读，请检查系统英语语音和音频输出。")).font(.caption).foregroundStyle(.secondary)
                }
            }.frame(maxWidth: .infinity).padding(.vertical, compact ? 4 : 12)
        default:
            Text(card.practiceTranslation.isEmpty ? T("暂无译文") : card.practiceTranslation)
                .font(.system(size: 17, weight: .medium))
                .lineSpacing(5).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func prepareSpelling() async {
        guard masked == nil else { return }
        let exercise = SpellingExercise(card: card)
        guard let spellingProfile, spellingProfile == store.profile else {
            masked = exercise.fallback
            return
        }
        preparing = true
        let selection = try? await store.spelling(exercise)
        guard !Task.isCancelled, !submitted else { return }
        if masked == nil {
            aiSelected = selection != nil
            masked = selection ?? exercise.fallback
        }
        preparing = false
        if card.practiceTranslation.isEmpty, spellingProfile == store.profile,
           let result = try? await store.practiceMeaning(for: card), !Task.isCancelled {
            var translated = card
            translated.back = result
            translation = translated.practiceTranslation
        }
    }

    private func panel(_ card: MemoCard, compact: Bool) -> some View {
        let book = store.library.books.first { $0.id == card.bookID }
        return VStack(alignment: .leading, spacing: compact ? 9 : 14) {
            HStack(spacing: 12) {
                if let book {
                    Label(book.displayTitle, systemImage: "book.closed")
                        .font(.callout.weight(.medium)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 12)
                CardStudyProgress(card: card, plan: store.library.plan, inline: true)
            }
            if !submitted {
                ScrollView { prompt(compact: compact) }
                    .frame(minHeight: 66, maxHeight: mode == .dictation ? 105 : .infinity)
                collapsibleHeader(title: T("今日学习"), systemImage: "square.and.pencil",
                                 expanded: showToday, action: { showToday.toggle() })
                if showToday {
                    answerEditor
                }
                collapsibleHeader(title: T("历史学习"), systemImage: "lightbulb",
                                 expanded: showHint, action: { showHint.toggle() })
                if showHint {
                    ScrollView {
                        if let memo = savedMemo ?? card.memo, !memo.isEmpty {
                            Text(displayMemo(memo) ?? "")
                                .font(.callout).foregroundStyle(.secondary)
                                .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            Text(T("暂无学习记录")).font(.callout).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }.frame(maxHeight: compact ? 120 : 180)
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: compact ? 12 : 18) {
                        Text(card.front).font(.system(size: 19, weight: .medium))
                            .lineSpacing(5).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(card.back.isEmpty ? translation : card.back).font(.system(size: 16)).foregroundStyle(.secondary)
                            .lineSpacing(4).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Divider()
                        Label(T("学习笔记"), systemImage: "lightbulb")
                            .font(.headline).foregroundStyle(MemoTheme.accent)
                        if let memo = savedMemo ?? card.memo, !memo.isEmpty {
                            Text(displayMemo(memo) ?? "")
                                .font(.callout).foregroundStyle(.secondary)
                                .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            Text(T("暂无学习记录")).font(.callout).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
        }
        .padding(compact ? 16 : 24).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .memoPanel(16).id(card.id)
    }

    @ViewBuilder
    private func collapsibleHeader(title: String, systemImage: String, expanded: Bool,
                                   action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 7) {
                Image(systemName: systemImage)
                    .imageScale(.small)
                    .frame(width: 16, height: 16, alignment: .center)
                Text(title)
                    .fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 8)
                Image(systemName: expanded ? "chevron.down" : "chevron.right")
                    .imageScale(.small)
            }
            .font(.callout.weight(.medium))
            .foregroundStyle(MemoTheme.accent)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var answerEditor: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        return TextEditor(text: $answer)
            .scrollContentBackground(.hidden)
            .font(.system(size: 16)).lineSpacing(4)
            .padding(.horizontal, 8).padding(.vertical, 10)
            .frame(minHeight: 100)
            .background { shape.fill(Color(red: 0.108, green: 0.108, blue: 0.116)) }
            .overlay(alignment: .topLeading) {
                if answer.isEmpty {
                    Text(mode == .zhEn ? T("在这里留下你的学习记录...") : T("在这里记录今天的学习笔记…"))
                        .font(.system(size: 16)).lineSpacing(4)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8).padding(.vertical, 10)
                        .allowsHitTesting(false)
                }
            }
            .overlay(shape.strokeBorder(MemoTheme.accent, lineWidth: 1.5))
    }

    private func actions(_ card: MemoCard) -> some View {
        HStack(spacing: 12) {
            Button {
                if submitted {
                    editing = store.library.cards.first { $0.id == card.id }
                } else {
                    speaker.stop()
                    if saveRecord() { submitted = true }
                }
            } label: {
                Label(submitted ? T("编辑") : T("查看原文"),
                      systemImage: submitted ? "pencil" : "doc.text")
            }.buttonStyle(CardActionStyle())
            Button {
                speaker.stop()
                if saveRecord() { next() }
            } label: {
                let completed = dailyIndex == count - 1
                Label(completed ? T("今日已经完成") : T("保存并继续"),
                      systemImage: completed ? "checkmark.circle.fill" : "arrow.right")
            }.buttonStyle(CardActionStyle(tint: MemoTheme.accent)).keyboardShortcut(.defaultAction)
        }
    }

    private func saveRecord() -> Bool {
        guard savedMemo == nil, !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return true }
        let formatter = DateFormatter()
        formatter.locale = memoLanguage.locale
        formatter.dateStyle = .medium
        let title = "\(formatter.string(from: Date())) · \(mode.title) · \(T("学习记录"))："
        var updated: String?
        let saved = store.edit { library in
            guard let i = library.cards.firstIndex(where: { $0.id == card.id }) else { return }
            library.cards[i].prependRecord(answer, title: title)
            updated = library.cards[i].memo
        }
        if saved { savedMemo = updated }
        return saved && updated != nil
    }
}

private func displayMemo(_ memo: String?) -> String? {
    memo?.replacingOccurrences(of: "\(T("你的翻译"))\n", with: "")
}

@MainActor
private final class DictationSpeaker: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    private var current: AVSpeechUtterance?
    private var startup: Task<Void, Never>?
    @Published private(set) var playing = false
    @Published private(set) var unavailable = false

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func toggle(_ text: String) {
        if playing { stop(); return }
        guard let voice = AVSpeechSynthesisVoice(language: "en-US") ??
                AVSpeechSynthesisVoice.speechVoices().first(where: { $0.language.hasPrefix("en-") }) else {
            unavailable = true
            return
        }
        unavailable = false
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.88
        current = utterance
        playing = true
        startup = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(8)) } catch { return }
            guard let self, !Task.isCancelled else { return }
            self.stop()
            self.unavailable = true
        }
        synthesizer.speak(utterance)
    }

    func stop() {
        startup?.cancel()
        startup = nil
        current = nil
        playing = false
        synthesizer.stopSpeaking(at: .immediate)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in
            guard let self, let current = self.current, ObjectIdentifier(current) == id else { return }
            self.startup?.cancel()
            self.startup = nil
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        ended(utterance)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        ended(utterance)
    }

    nonisolated private func ended(_ utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in
            guard let self, let current = self.current, ObjectIdentifier(current) == id else { return }
            self.startup?.cancel()
            self.startup = nil
            self.current = nil
            self.playing = false
        }
    }
}

/// The review sheet owns its size, so changing cards cannot reset the user's window frame.
private struct ReviewSheetPresenter: NSViewRepresentable {
    @Binding var session: Session?
    let store: MemoStore

    func makeNSView(context: Context) -> Anchor {
        let anchor = Anchor()
        let session = $session
        anchor.closeSession = { session.wrappedValue = nil }
        return anchor
    }

    func updateNSView(_ anchor: Anchor, context: Context) {
        guard let session else { anchor.close(); return }
        guard anchor.sheet == nil, let parent = anchor.window else { return }
        // Do not capture the homepage Binding in the child window's SwiftUI graph.
        // That graph can be dismantled by a Tab switch before this window is closed.
        let close = anchor.closeSession
        let root = ReviewSession(session: session, close: close)
            .environmentObject(store)
            .environment(\.locale, context.environment.locale)
            .environment(\.layoutDirection, context.environment.layoutDirection)
            .environment(\.colorScheme, .dark)
            .tint(MemoTheme.accent)
        let content = NSHostingView(rootView: root)
        content.sizingOptions = []
        let parentFrame = parent.frame
        let sidebarWidth = Self.sidebarWidth
        let initial = NSSize(
            width: max(Self.minimum.width, parentFrame.width - sidebarWidth),
            height: Self.defaultSize.height
        )
        let sheet = NSWindow(contentRect: NSRect(origin: .zero, size: initial),
                             styleMask: [.titled, .fullSizeContentView, .resizable],
                             backing: .buffered, defer: false)
        sheet.isReleasedWhenClosed = false
        sheet.titleVisibility = .hidden
        sheet.titlebarAppearsTransparent = true
        [.closeButton, .miniaturizeButton, .zoomButton].forEach {
            sheet.standardWindowButton($0)?.isHidden = true
        }
        sheet.isMovableByWindowBackground = true
        sheet.backgroundColor = NSColor(MemoTheme.canvas)
        sheet.appearance = NSAppearance(named: .darkAqua)
        sheet.contentView = content
        anchor.sheet = sheet
        // Present as a non-modal child window: an attached modal sheet's session
        // blocks the app from quitting while the review flow is open.
        var frame = sheet.frame
        frame.origin.x = parentFrame.minX + sidebarWidth
        frame.origin.y = parentFrame.midY - frame.height / 2
        sheet.setFrame(frame, display: false)
        parent.addChildWindow(sheet, ordered: .above)
        sheet.makeKeyAndOrderFront(nil)
        sheet.contentMinSize = Self.minimum
    }

    static let minimum = NSSize(width: 640, height: 520)
    static let defaultSize = NSSize(width: 1180, height: 700)
    private static let sidebarWidth: CGFloat = 208

    static func dismantleNSView(_ anchor: Anchor, coordinator: ()) { anchor.close() }

    final class Anchor: NSView {
        var sheet: NSWindow?
        var closeSession: () -> Void = {}

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            NotificationCenter.default.addObserver(self, selector: #selector(parentWillClose),
                                                   name: NSWindow.willCloseNotification, object: window)
        }

        @objc private func parentWillClose() { close() }

        func close() {
            guard let sheet else { return }
            self.sheet = nil
            sheet.contentView = nil
            // Tab switching dismantles this representable during a SwiftUI graph update.
            // Detach its hosting view before the deferred AppKit window teardown.
            DispatchQueue.main.async { [weak self] in
                sheet.parent?.removeChildWindow(sheet)
                sheet.close()
                self?.closeSession()
            }
        }
    }
}
