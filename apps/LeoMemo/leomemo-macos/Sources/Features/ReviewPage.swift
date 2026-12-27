import AppKit
import SwiftUI
import AVFoundation
import LeogotoMemoKit

struct ReviewPage: View {
    @EnvironmentObject private var store: MemoStore
    @State private var session: Session?
    @State private var addingItem = false
    @State private var pendingPractice: Session?
    @State private var cardList: CardList?
    @AppStorage("memo.review.mode.v1") private var reviewModeRaw = ReviewMode.smart.rawValue
    @State private var showingModes = false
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
                    freeReviewPanel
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
            Button(T("本机选词")) {
                var local = pending
                local.spellingProfile = nil
                session = local
            }
            Button(T("取消"), role: .cancel) {}
        } message: { _ in
            Text(T("拼写模式会把当前条目的原文和候选题发送到所选模型，可能产生费用。"))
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

    private var freeReviewPanel: some View {
        FreeReviewPanel { round in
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
        formatter.locale = memoLanguage.locale
        formatter.setLocalizedDateFormatFromTemplate("MMMdEEE")
        return formatter.string(from: store.today)
    }

    private var emptyPanel: some View {
        VStack(spacing: 16) {
            Image(systemName: "rectangle.stack").font(.largeTitle).foregroundStyle(.secondary)
            Text(T("暂无条目")).font(.headline)
            freeReviewPanel
            Button(T("前往学习库")) { store.section = .library }
        }.padding(32).frame(maxWidth: .infinity).memoPanel(16)
    }

    private func mainPanel(queue: StudyQueue, done: Int, total: Int) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 0) {
                ringView(progress: queue.progress)
                statColumn("\(queue.due.count)", T("待复习")) {
                    cardList = CardList(title: T("待复习"), cards: queue.due)
                }
                vDivider
                statColumn("\(queue.fresh.count)", T("待学习")) {
                    cardList = CardList(title: T("待学习"), cards: queue.fresh)
                }
                vDivider
                statColumn("\(done) / \(total)", T("已完成")) {
                    cardList = CardList(title: T("已完成"), cards: queue.completedCards)
                }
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

    private func ringView(progress: Double) -> some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.10), lineWidth: 8)
            Circle().trim(from: 0, to: progress)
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
        Rectangle().fill(Color.primary.opacity(0.10)).frame(width: 1, height: 38)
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
        ZStack(alignment: .trailing) {
            Button { showingModes = true } label: {
                HStack(spacing: 8) {
                    Image(systemName: reviewMode.icon).foregroundColor(MemoTheme.accent)
                    (Text(T("学习模式"))
                    + Text(verbatim: " · ")
                    + Text(reviewMode.title).foregroundColor(MemoTheme.accent))
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    Image(systemName: "chevron.down").font(.caption.bold())
                        .frame(width: 12, height: 12)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14).frame(width: 232, height: 30)
                .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Color.clear
                .frame(width: 16, height: 16)
                .padding(.trailing, 14)
                .popover(isPresented: $showingModes, arrowEdge: .bottom) {
                    modeList
                }
        }
    }

    private var modeList: some View {
        ScrollView {
            VStack(spacing: 4) {
                modeGroup(title: T("默认"), modes: [.smart])
                modeGroup(title: "Level 1", modes: [.card])
                modeGroup(title: "Level 2", modes: [.cloze])
                modeGroup(title: "Level 3", modes: [.dictation])
                modeGroup(title: "Level 4", modes: [.zhEn])
            }.padding(6)
        }
        .frame(width: 220)
        .memoPopoverPanel()
    }

    @ViewBuilder
    private func modeGroup(title: String, modes: [ReviewMode]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
                .padding(.horizontal, 10).padding(.top, 5)
            ForEach(modes) { mode in modeRow(mode) }
        }
    }

    private func modeRow(_ mode: ReviewMode) -> some View {
        let checked = mode == reviewMode
        return Button {
            if mode.enabled { reviewModeRaw = mode.rawValue; showingModes = false }
        } label: {
            HStack(spacing: 9) {
                Image(systemName: mode.icon).foregroundStyle(MemoTheme.accent)
                Text(mode.title).lineLimit(1)
                Spacer()
                if checked { Image(systemName: "checkmark").foregroundStyle(MemoTheme.accent) }
            }
            .padding(.horizontal, 10).frame(height: 34)
            .background(Color.primary.opacity(checked ? 0.09 : 0), in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!mode.enabled)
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

private struct FreeReviewPanel: View {
    @EnvironmentObject private var store: MemoStore
    let start: (FreeReview?) -> Void
    @AppStorage("memo.review.books.v1") private var storedBookIDs: String = ""
    @State private var selection: Set<UUID> = []
    @State private var showingBooks = false

    var body: some View {
        let cards = store.library.cards.filter { !$0.mastered }
        let counts = Dictionary(grouping: cards, by: \.bookID).mapValues(\.count)
        let books = store.library.books.filter { counts[$0.id] != nil }
        let selected = books.filter { selection.contains($0.id) }
        let scope = cards.filter { selection.isEmpty || selection.contains($0.bookID) }
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                title.fixedSize()
                Spacer(minLength: 0)
                controls(selected, scope, books, counts)
            }
            VStack(alignment: .leading, spacing: 12) {
                title
                controls(selected, scope, books, counts)
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .memoPanel(14)
        .onAppear {
            selection = Set(storedBookIDs.split(separator: ",").compactMap { UUID(uuidString: String($0)) })
        }
        .onChange(of: selection) { sel in
            storedBookIDs = sel.map(\.uuidString).joined(separator: ",")
        }
        .onChange(of: books.map(\.id)) { ids in
            selection.formIntersection(ids)
        }
    }

    private var title: some View {
        HStack(spacing: 12) {
            Image(systemName: "shuffle").foregroundStyle(MemoTheme.accent)
            Text(T("自由复习"))
        }.font(.system(size: 17, weight: .bold))
    }

    private func controls(_ selected: [Notebook], _ cards: [MemoCard], _ books: [Notebook], _ counts: [UUID: Int]) -> some View {
        HStack(spacing: 16) {
            ZStack(alignment: .trailing) {
                Button { showingBooks = true } label: {
                    HStack {
                        Text(selected.first?.displayTitle ?? T("全部素材本")).lineLimit(1)
                        if selected.count > 1 {
                            Text(verbatim: "+\(selected.count - 1)")
                                .foregroundStyle(MemoTheme.accent).fixedSize()
                        }
                        Spacer(minLength: 6)
                        Image(systemName: "chevron.down").font(.caption.bold())
                    }
                    .padding(.horizontal, 14).frame(width: 164, height: 36)
                    .background(Color.primary.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))
                    .contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(cards.isEmpty)

                Color.clear
                    .frame(width: 16, height: 16)
                    .padding(.trailing, 14)
                    .popover(isPresented: $showingBooks, arrowEdge: .bottom) {
                        ScrollView {
                            VStack(spacing: 2) {
                                option(nil, count: nil)
                                ForEach(books) { item in
                                    Divider().padding(.leading, 34)
                                    option(item, count: counts[item.id])
                                }
                            }.padding(6)
                        }
                        .frame(width: 244, height: min(330, 50 + CGFloat(books.count) * 41))
                        .memoPopoverPanel()
                    }
            }
            Button { start(store.library.freeReview(in: selection)) } label: {
                HStack(spacing: 9) {
                    Text(T("开始复习"))
                    Image(systemName: "arrow.right")
                }
                .foregroundStyle(MemoTheme.accent)
                .padding(.horizontal, 18).frame(minWidth: 128, minHeight: 36)
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.primary.opacity(0.2)))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(cards.isEmpty && !store.library.cards.isEmpty)
            .contextMenu {
                if cards.contains(where: { $0.started == nil }) {
                    Button(T("学习新条目")) { start(store.library.freeReview(.newItems, in: selection)) }
                }
                if cards.contains(where: { $0.started != nil }) {
                    Button(T("复习已学条目")) { start(store.library.freeReview(.learnedItems, in: selection)) }
                }
            }
        }.font(.headline)
    }

    private func option(_ book: Notebook?, count: Int?) -> some View {
        let checked = book.map { selection.contains($0.id) } ?? selection.isEmpty
        return Button {
            if let id = book?.id {
                selection.formSymmetricDifference([id])
            } else {
                selection.removeAll()
            }
        } label: {
            HStack(spacing: 9) {
                Image(systemName: "checkmark").foregroundStyle(MemoTheme.accent).opacity(checked ? 1 : 0)
                Text(book?.displayTitle ?? T("全部素材本")).lineLimit(1)
                Spacer()
                if let count { Text(verbatim: String(count)).monospacedDigit().foregroundStyle(.secondary) }
            }
            .padding(.horizontal, 10).frame(height: 36)
            .background(Color.primary.opacity(checked ? 0.09 : 0), in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(checked ? .isSelected : [])
    }
}

private struct ReviewSession: View {
    @EnvironmentObject private var store: MemoStore
    @State var session: Session
    let close: () -> Void
    @State private var index = 0
    @State private var turn = UUID()
    @State private var furthestIndex = 0
    @State private var drafts: [Int: PracticeDraft] = [:]

    private func availableIndex(_ indices: some Sequence<Int>) -> Int? {
        let active = Set(store.library.cards.lazy.filter { !$0.mastered }.map(\.id))
        return indices.first { active.contains(session.cards[$0].id) }
    }

    private func goBack(to target: Int, saving draft: PracticeDraft) {
        drafts[index] = draft
        index = target
        turn = UUID()
    }

    private var finishesNotebook: Bool {
        session.freeReview?.isSingleNotebook == true && index + 1 == session.cards.count
    }
    var body: some View {
        content.memoResizeGrips(minimum: ReviewSheetPresenter.minimum)
        .frame(minWidth: ReviewSheetPresenter.minimum.width, maxWidth: .infinity,
               minHeight: ReviewSheetPresenter.minimum.height, maxHeight: .infinity)
        .background(MemoTheme.canvas)
        .ignoresSafeArea()
    }

    @ViewBuilder
    private var content: some View {
        if session.cards.indices.contains(index) {
            let original = session.cards[index]
            let card = store.library.cards.first { $0.id == original.id } ?? original
            let previous = availableIndex((0..<index).reversed())
            let draft = drafts[index] ?? PracticeDraft()
            let mode = session.mode.resolved(for: original, in: store.library.plan)
            PracticeCard(card: card, mode: mode, smart: session.mode == .smart,
                         dailyIndex: session.freeReview == nil ? index : nil,
                         finishesNotebook: finishesNotebook, count: session.cards.count, spellingProfile: session.spellingProfile,
                         assisted: session.assisted,
                         selectStage: { selectStage($0, for: card) },
                         archive: { proceed(card, archive: true) },
                         close: close, next: { proceed(card) }, edited: { syncAfterEditing(card) },
                         previous: previous.map { target in { goBack(to: target, saving: $0) } },
                         answer: draft.answer, showToday: draft.showToday,
                         masked: draft.masked, aiSelected: draft.aiSelected)
                .id(turn)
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
        // Revisiting a completed item must not consume another daily slot.
        let mode = index < furthestIndex ? nil : session.gradingMode(for: card)
        if mode != nil || archive {
            // Record the actual task before archiving, so a new card consumes
            // a new-item slot and an extra practice never uses either daily limit.
            var recorded = false
            let saved = store.edit { library in
                if let mode { recorded = library.grade(card.id, .known, mode: mode) }
                if archive { library.markMastered(card.id) }
            }
            guard saved else { return }
            guard recorded || archive else { close(); return }
        }
        advance()
    }

    private func advance() {
        drafts[index] = nil
        if finishesNotebook { close(); return }
        turn = UUID()
        if index < furthestIndex {
            guard let target = availableIndex((index + 1)...furthestIndex) else { close(); return }
            index = target
            return
        }
        if index + 1 == session.cards.count,
           let nextPass = session.freeReview?.nextPass(in: store.library) {
            var next = Session(nextPass, mode: session.mode)
            next.spellingProfile = session.spellingProfile
            session = next
            drafts.removeAll()
            furthestIndex = 0
            index = 0
        } else if index + 1 == session.cards.count {
            close()
        } else {
            index += 1
            furthestIndex = index
        }
    }
}

private struct PracticeDraft {
    var answer = ""
    var showToday = false
    var masked: String?
    var aiSelected = false
}

/// Each presentation owns its task, audio and draft, even on a one-card free-review loop.
private struct PracticeCard: View {
    @EnvironmentObject private var store: MemoStore
    let card: MemoCard
    let mode: ReviewMode
    let smart: Bool
    let dailyIndex: Int?
    let finishesNotebook: Bool
    let count: Int
    let spellingProfile: ModelProfile?
    let assisted: Bool
    let selectStage: (Int) -> Void
    let archive: () -> Void
    @State private var hint = ""
    @State private var loading = false
    @State private var retry = 0
    @State private var hintError: String?
    let close: () -> Void
    let next: () -> Void
    let edited: () -> Void
    let previous: ((PracticeDraft) -> Void)?
    @State var answer: String
    @FocusState private var answerFocused: Bool
    @State private var submitted = false
    @State var showToday: Bool
    @State private var showHint = false
    @State private var editing: MemoCard?
    @State private var reading = false
    @State private var savedMemo: String?
    @State var masked: String?
    @State var aiSelected: Bool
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
                if assisted && mode == .card && !submitted {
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
                    .task(id: "\(card.id)-\(retry)") { await loadHint(card) }
                }
                actions(card)
            }
            .padding(.top, compact ? 17 : 21)
            .padding(.horizontal, compact ? 20 : 28)
            .padding(.bottom, compact ? 20 : 28)
        }
        .disabled(reading)
        .accessibilityHidden(reading)
        .overlay {
            if reading {
                ArticleReader(card: card) { reading = false }
            }
        }
        .sheet(item: $editing, onDismiss: finishEditing) { item in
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
                if card.kind == .paragraph {
                    Button { speaker.stop(); reading = true } label: {
                        Label(T("阅读"), systemImage: "book")
                    }.buttonStyle(.plain).foregroundStyle(MemoTheme.linkAccent)
                }
                if mode == .card {
                    Button {
                        if saveRecord() { archive() }
                    } label: {
                        Label(T("移入已掌握"), systemImage: "checkmark.seal")
                    }.buttonStyle(.plain).foregroundStyle(.secondary)
                }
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
        case .card:
            VStack(alignment: .leading, spacing: compact ? 6 : 10) {
                Text(card.front).font(.system(size: card.kind == .word ? 26 : 16, weight: .medium))
                if !card.definition.isEmpty {
                    Text(card.definition).font(.system(size: 16)).foregroundStyle(.secondary)
                }
            }
            .lineSpacing(4).textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
        case .cloze:
            VStack(alignment: .leading, spacing: 6) {
                if preparing {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text(T("AI 选词")).font(.caption).foregroundStyle(.secondary)
                        Button(T("本机选词")) {
                            useLocalMask = true
                            masked = SpellingExercise(card: card).fallback
                            preparing = false
                        }
                        .controlSize(.small)
                    }
                } else if let masked {
                    HStack {
                        Text(SpellingExercise.displayMask(masked, for: card)).font(.system(size: card.kind == .word ? 23 : 17, weight: .medium))
                            .lineSpacing(5).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(aiSelected ? T("AI 选词") : T("本机选词")).memoBadge(MemoTheme.accent)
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
                CardStudyProgress(card: card, plan: store.library.plan, inline: true,
                                  onSelect: mode == .card ? changeStage : nil)
            }
            if !submitted {
                ScrollView { prompt(compact: compact) }
                    .frame(minHeight: 66, maxHeight: mode == .dictation ? 105 : .infinity)
                collapsibleHeader(title: T("今日学习"), systemImage: "square.and.pencil",
                                 expanded: showToday, action: { showToday.toggle() })
                if showToday {
                    answerEditor
                }
                collapsibleHeader(title: T("学习记录"), systemImage: "lightbulb",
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
                        if let memo = previewMemo, !memo.isEmpty {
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
            .focused($answerFocused)
            .scrollContentBackground(.hidden)
            .scrollIndicators(.hidden)
            .font(.system(size: 16)).lineSpacing(4)
            .padding(.horizontal, 8).padding(.vertical, 10)
            .frame(height: 80)
            .background { shape.fill(Color(red: 0.108, green: 0.108, blue: 0.116)) }
            .overlay(alignment: .topLeading) {
                // IME marked text can appear before the binding receives committed text.
                if answer.isEmpty && !answerFocused {
                    Text(mode == .zhEn ? T("在这里留下你的学习记录...") : T("在这里记录今天的学习笔记…"))
                        .font(.system(size: 12)).lineSpacing(4)
                        .foregroundStyle(.secondary)
                        .padding(.leading, 13).padding(.trailing, 8).padding(.vertical, 10)
                        .allowsHitTesting(false)
                }
            }
            .overlay(shape.strokeBorder(MemoTheme.accent, lineWidth: 1.5))
    }

    private func finishEditing() {
        if let updated = store.library.cards.first(where: { $0.id == card.id }) {
            if updated.mastered && !saveRecord() { return }
            if updated.front != card.front || updated.kind != card.kind {
                masked = nil
                aiSelected = false
                preparing = false
                useLocalMask = false
                translation = ""
            } else if updated.back != card.back {
                translation = ""
            }
        }
        savedMemo = nil
        edited()
    }

    private func changeStage(_ stage: Int) {
        guard saveRecord() else { return }
        answer = ""
        savedMemo = nil
        selectStage(stage)
    }

    private func actions(_ card: MemoCard) -> some View {
        HStack(spacing: 12) {
            if submitted {
                Button { submitted = false } label: {
                    Label(T("返回"), systemImage: "arrow.left")
                }.buttonStyle(CardActionStyle())
            } else {
                Button {
                    speaker.stop()
                    previous?(PracticeDraft(answer: answer, showToday: showToday,
                                            masked: masked, aiSelected: aiSelected))
                } label: {
                    Label(T("上一个"), systemImage: "chevron.left")
                }
                .buttonStyle(CardActionStyle())
                .disabled(previous == nil)
                .opacity(previous == nil ? 0.45 : 1)
            }
            Button {
                if submitted {
                    editing = store.library.cards.first { $0.id == card.id }
                } else {
                    speaker.stop()
                    submitted = true
                }
            } label: {
                Label(submitted ? T("编辑") : T("查看原文"),
                      systemImage: submitted ? "pencil" : "doc.text")
            }.buttonStyle(CardActionStyle())
            Button {
                speaker.stop()
                if saveRecord() { next() }
            } label: {
                let completed = finishesNotebook || dailyIndex == count - 1
                let title = finishesNotebook ? T("保存并结束") : (completed ? T("今日已经完成") : T("保存并继续"))
                Label(title,
                      systemImage: completed ? "checkmark.circle.fill" : "arrow.right")
            }.buttonStyle(CardActionStyle(tint: MemoTheme.accent)).keyboardShortcut(.defaultAction)
        }
    }

    private var recordBody: String {
        guard mode == .cloze || mode == .dictation else { return answer }
        let mistakes = card.spellingMistakes(in: answer, mask: masked)
        guard !mistakes.isEmpty else { return answer }
        return answer + "\n× " + mistakes.joined(separator: ", ")
    }

    private var previewMemo: String? {
        var preview = card
        preview.prependRecord(recordBody, title: recordTitle)
        return preview.memo
    }

    private var recordTitle: String {
        let formatter = DateFormatter()
        formatter.locale = memoLanguage.locale
        formatter.dateStyle = .medium
        return "\(formatter.string(from: Date())) · \(mode.title) · \(T("学习记录"))："
    }

    private func saveRecord() -> Bool {
        guard savedMemo == nil, !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return true }
        let title = recordTitle
        var updated: String?
        let saved = store.edit { library in
            guard let i = library.cards.firstIndex(where: { $0.id == card.id }) else { return }
            library.cards[i].prependRecord(recordBody, title: title)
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
        // Only the main SwiftUI scene can be restored. This child needs a live session.
        sheet.isRestorable = false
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
