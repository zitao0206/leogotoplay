import AppKit
import SwiftUI
import LeogotoMemoKit

struct ReviewPage: View {
    @EnvironmentObject private var store: MemoStore
    @State private var session: Session?
    @State private var addingItem = false
    @State private var needsKey = false
    @State private var confirmAI = false

    var body: some View {
        let queue = store.queue
        ScrollView {
            VStack(spacing: 16) {
                if !store.library.cards.isEmpty {
                    VStack(spacing: 13) {
                        HStack {
                            statistic("\(queue.due.count)", T("待复习"))
                            statistic("\(queue.fresh.count)", T("待学习"))
                            statistic("\(queue.reviewed + queue.learned)", T("今日完成"))
                            statistic("\(Int((queue.progress * 100).rounded()))%", T("今日进度"))
                        }
                        ProgressView(value: queue.progress).progressViewStyle(.linear)
                    }.padding(18).memoPanel(16)
                }

                if store.library.cards.isEmpty {
                    VStack(spacing: 16) {
                        Image(systemName: "rectangle.stack").font(.largeTitle).foregroundStyle(.secondary)
                        Text(T("暂无条目")).font(.headline)
                        freeReviewButton
                        Button(T("前往资料库")) { store.section = .library }
                    }.padding(32).frame(maxWidth: .infinity).memoPanel(16)
                } else if queue.isComplete {
                    VStack(spacing: 16) {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 38)).foregroundStyle(.green)
                        Text(T("今天的复习已完成")).font(.title2.bold())
                        freeReviewButton
                        if queue.practiced > 0 {
                            Text(String(format: T("今日自由复习 %d 条"), queue.practiced))
                                .font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    .padding(32).frame(maxWidth: .infinity).memoPanel(16)
                } else {
                    HStack(spacing: 12) {
                        Button(T("直接开始")) { session = Session(cards: queue.cards) }.primaryAction()
                        Button {
                            if store.profile == nil { needsKey = true } else { confirmAI = true }
                        } label: {
                            Label(T("AI协助"), systemImage: "sparkles")
                        }.primaryAction()
                        freeReviewButton
                    }
                    dailyList(T("待复习"), cards: queue.due)
                    dailyList(T("待学习"), cards: queue.fresh)
                }
            }.padding(24)
        }
        .background(ReviewSheetPresenter(session: $session, store: store))
        .sheet(isPresented: $addingItem, onDismiss: {
            if let round = store.library.freeReview() { session = Session(round) }
        }) {
            CardEditor(card: nil, defaultBook: store.library.books.first).allowsAppTermination()
        }
        .alert(T("请先配置云端 Key"), isPresented: $needsKey) {
            Button(T("模型配置")) { store.showModel = true }
            Button(T("取消"), role: .cancel) {}
        }
        .dialogAllowsAppTermination()
        .alert(T("AI协助"), isPresented: $confirmAI) {
            Button(T("开始")) { session = Session(cards: queue.cards, assisted: true) }
            Button(T("取消"), role: .cancel) {}
        } message: {
            Text(T("每张卡的原文会发送至你配置的模型生成提示，可能产生费用。"))
        }
        .dialogAllowsAppTermination()
    }

    private var freeReviewButton: some View {
        FreeReviewButton { round in
            if let round { session = Session(round) }
            else { addingItem = true }
        }
    }

    @ViewBuilder private func dailyList(_ title: String, cards: [MemoCard]) -> some View {
        if !cards.isEmpty {
            HStack {
                Text(title)
                Spacer()
                Text(String(format: T("%d 条"), cards.count))
            }.foregroundStyle(.secondary).padding(.top, 10)
            LazyVStack(spacing: 8) {
                ForEach(cards) { card in
                    Button { session = Session(cards: [card]) } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(card.title).font(.system(size: 14, weight: .medium)).lineLimit(1)
                                let detail = card.definition.isEmpty ? card.memoryNote : card.definition
                                if !detail.isEmpty {
                                    Text(detail).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                            Spacer(minLength: 4)
                            Text(card.kind.label).memoBadge(card.kind.color)
                            if let day = card.stageDay(in: store.library.plan) {
                                if day > 0 {
                                    Text(card.roundLabel(in: store.library.plan))
                                        .font(.caption).foregroundStyle(.secondary).fixedSize()
                                }
                                Text(verbatim: "D\(day)").memoBadge(day == 0 ? .blue : MemoTheme.accent)
                            }
                            Circle().fill(card.recall?.color ?? .orange).frame(width: 7, height: 7)
                            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 14).frame(minHeight: 60).memoPanel(11).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        }
    }

    private func statistic(_ number: String, _ label: String) -> some View {
        VStack(spacing: 5) {
            Text(number).font(.system(size: 25, weight: .bold, design: .rounded)).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity)
    }
}

private struct Session {
    var cards: [MemoCard]
    let assisted: Bool
    let freeReview: FreeReview?

    init(cards: [MemoCard], assisted: Bool = false) {
        self.cards = cards
        self.assisted = assisted
        freeReview = nil
    }

    init(_ round: FreeReview) {
        cards = round.cards
        assisted = false
        freeReview = round
    }

    func gradingMode(for card: MemoCard) -> StudyMode? {
        guard let freeReview else { return .daily }
        return freeReview.gradingMode(for: card.id)
    }
}

private struct FreeReviewButton: View {
    @EnvironmentObject private var store: MemoStore
    let start: (FreeReview?) -> Void

    var body: some View {
        Button { start(store.library.freeReview()) } label: {
            Label(T("自由复习"), systemImage: "shuffle")
        }
        .primaryAction()
        .help(T("全部条目"))
        .contextMenu {
            let cards = store.library.cards
            let ids = Set(cards.map(\.bookID))
            if cards.contains(where: { $0.started == nil && !$0.mastered }) {
                Button(T("学习新条目")) { start(store.library.freeReview(.newItems)) }
            }
            if cards.contains(where: { $0.started != nil || $0.mastered }) {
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
    @State private var showNotes = true
    @State private var hint = ""
    @State private var loading = false
    @State private var retry = 0
    @State private var failed = false
    @State private var known = 0
    @State private var unsure = 0
    @State private var missed = 0
    @State private var memoDraft = ""
    private var practiceCount: Int { known + unsure + missed }

    var body: some View {
        GeometryReader { geometry in
            content(compact: geometry.size.height < 600)
                .overlay(alignment: .topLeading) {
                    ReviewResizeGrip(corner: .topLeft).frame(width: 26, height: 26)
                }
                .overlay(alignment: .topTrailing) {
                    ReviewResizeGrip(corner: .topRight).frame(width: 26, height: 26)
                }
                .overlay(alignment: .bottomLeading) {
                    ReviewResizeGrip(corner: .bottomLeft).frame(width: 26, height: 26)
                }
                .overlay(alignment: .bottomTrailing) {
                    ReviewResizeGrip(corner: .bottomRight, resizable: true)
                        .frame(width: 26, height: 26).help(T("调整窗口大小"))
                }
        }
        .frame(minWidth: ReviewSheetPresenter.minimum.width, maxWidth: .infinity,
               minHeight: ReviewSheetPresenter.minimum.height, maxHeight: .infinity)
        .background(MemoTheme.canvas)
        .ignoresSafeArea()
    }

    private func closeAction() {
        if session.freeReview != nil {
            if practiceCount == 0 { close() } else { index = session.cards.count }
        } else { close() }
    }

    private func content(compact: Bool) -> some View {
        VStack(spacing: compact ? 12 : 20) {
            if session.cards.indices.contains(index) {
                let card = session.cards[index]
                if session.freeReview != nil {
                    HStack {
                        Text(T("自由复习")).font(.title2.bold())
                        Spacer()
                    }
                }
                face(card, compact: compact)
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
                    }.frame(height: compact ? 48 : 65)
                    .task(id: "\(index)-\(retry)") { await loadHint(card) }
                }
                HStack(spacing: 12) {
                    Button { proceed(card, archive: true) } label: {
                        Label(T("移入已掌握"), systemImage: "checkmark.seal")
                            .font(.headline).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 42)
                            .background(Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    Button { proceed(card) } label: {
                        Label(T("下一个"), systemImage: "arrow.right")
                            .font(.headline).foregroundStyle(MemoTheme.accent)
                            .frame(maxWidth: .infinity, minHeight: 42)
                            .background(MemoTheme.accent.opacity(0.13), in: RoundedRectangle(cornerRadius: 10))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).keyboardShortcut(.defaultAction)
                    Button { closeAction() } label: {
                        Label(T("关闭"), systemImage: "xmark")
                            .font(.headline).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 42)
                            .background(Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).keyboardShortcut(.cancelAction)
                }
            } else {
                finished
            }
        }
        .padding(.top, compact ? 17 : 21)
        .padding(.horizontal, compact ? 20 : 28)
        .padding(.bottom, compact ? 20 : 28)
        .onAppear { memoDraft = session.cards.first?.memo ?? "" }
        .onChange(of: index) { _ in
            if session.cards.indices.contains(index) { memoDraft = session.cards[index].memo ?? "" }
        }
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
                Label(T("记忆要点"), systemImage: "lightbulb")
                    .font(.headline).foregroundStyle(MemoTheme.accent)
                Spacer()
                Button { showNotes.toggle() } label: {
                    Image(systemName: showNotes ? "eye.slash" : "eye")
                        .frame(width: 30, height: 22).contentShape(Rectangle())
                }
                .buttonStyle(.plain).keyboardShortcut(.space, modifiers: [])
                .help(showNotes ? T("隐藏记忆要点") : T("显示记忆要点"))
                .accessibilityLabel(showNotes ? T("隐藏记忆要点") : T("显示记忆要点"))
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
        // Tap D0 again on a learned card to reset it back to a brand-new word.
        if index == 0 && card.started != nil {
            guard store.edit({ $0.restart(card.id) }) else { return }
            if let i = session.cards.firstIndex(where: { $0.id == card.id }) {
                var updated = session.cards[i]
                updated.resetToNew()
                session.cards[i] = updated
            }
            return
        }
        guard store.edit({ $0.setStage(card.id, stageIndex: index) }) else { return }
        if let i = session.cards.firstIndex(where: { $0.id == card.id }) {
            var updated = session.cards[i]
            updated.applyStage(index, plan: store.library.plan)
            session.cards[i] = updated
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
        known += 1
        advance()
    }

    private func advance() {
        showNotes = true
        hint = ""
        failed = false
        if index + 1 == session.cards.count,
           let nextPass = session.freeReview?.nextPass(in: store.library) {
            session = Session(nextPass)
            index = 0
        } else if index + 1 == session.cards.count {
            close()
        } else {
            index += 1
        }
    }

    private var finished: some View {
        let queue = store.queue
        return VStack(spacing: 18) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 52)).foregroundStyle(.green)
            Text(T("本轮完成")).font(.title.bold())
            Text(session.freeReview != nil
                 ? String(format: T("本次共练习 %d 次"), practiceCount)
                 : String(format: T("共 %d 张卡片 · 按算法重新排期"), session.cards.count))
                .foregroundStyle(.secondary)
            HStack(spacing: 22) {
                finishStat(known, Recall.known.label, Recall.known.color)
                finishStat(unsure, Recall.unsure.label, Recall.unsure.color)
                finishStat(missed, Recall.missed.label, Recall.missed.color)
            }
            HStack(spacing: 12) {
                if !queue.isComplete {
                    Button(T("直接开始")) { start(Session(cards: queue.cards)) }.primaryAction()
                }
                if !store.library.cards.isEmpty {
                    FreeReviewButton { round in
                        if let round { start(Session(round)) }
                    }
                }
            }
            Button(T("返回首页")) { close() }.keyboardShortcut(.cancelAction)
        }
    }

    private func start(_ nextSession: Session) {
        session = nextSession
        index = 0
        showNotes = true
        hint = ""
        loading = false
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

/// The review sheet owns its size, so changing cards cannot reset the user's window frame.
private struct ReviewSheetPresenter: NSViewRepresentable {
    @Binding var session: Session?
    let store: MemoStore

    func makeNSView(context: Context) -> Anchor { Anchor() }

    func updateNSView(_ anchor: Anchor, context: Context) {
        guard let session else { anchor.close(); return }
        guard anchor.sheet == nil, let parent = anchor.window else { return }
        let root = ReviewSession(session: session, close: { self.session = nil })
            .environmentObject(store)
            .environment(\.locale, context.environment.locale)
            .environment(\.layoutDirection, context.environment.layoutDirection)
            .environment(\.colorScheme, .dark)
            .tint(MemoTheme.accent)
        let content = NSHostingView(rootView: root)
        content.sizingOptions = []
        let visible = parent.screen?.visibleFrame.size ?? NSScreen.main?.visibleFrame.size
        let initial = NSSize(width: max(Self.minimum.width, min(852, (visible?.width ?? 920) - 64)),
                             height: max(Self.minimum.height, min(663, (visible?.height ?? 750) - 80)))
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
        let parentFrame = parent.frame
        var frame = sheet.frame
        frame.origin.x = parentFrame.midX - frame.width / 2
        frame.origin.y = parentFrame.midY - frame.height / 2
        sheet.setFrame(frame, display: false)
        parent.addChildWindow(sheet, ordered: .above)
        sheet.makeKeyAndOrderFront(nil)
        sheet.contentMinSize = Self.minimum
    }

    static let minimum = NSSize(width: 640, height: 520)

    static func dismantleNSView(_ anchor: Anchor, coordinator: ()) { anchor.close() }

    final class Anchor: NSView {
        var sheet: NSWindow?

        func close() {
            guard let sheet else { return }
            sheet.parent?.removeChildWindow(sheet)
            sheet.orderOut(nil)
            self.sheet = nil
        }
    }
}

private struct ReviewResizeGrip: NSViewRepresentable {
    enum Corner { case topLeft, topRight, bottomLeft, bottomRight }
    let corner: Corner
    var resizable: Bool = false

    func makeNSView(context: Context) -> Grip {
        let grip = Grip()
        grip.corner = corner
        grip.resizable = resizable
        return grip
    }

    func updateNSView(_ nsView: Grip, context: Context) {
        nsView.corner = corner
        nsView.resizable = resizable
    }

    final class Grip: NSView {
        var corner: Corner = .bottomRight
        var resizable = false
        private var dragStart: (point: NSPoint, frame: NSRect)?

        override func draw(_ dirtyRect: NSRect) {
            NSColor.tertiaryLabelColor.setStroke()
            let lines = NSBezierPath()
            lines.lineWidth = 1.5
            lines.lineCapStyle = .round
            let mx = bounds.maxX
            let my = bounds.maxY
            for offset in [5.0, 9.0, 13.0] {
                switch corner {
                case .bottomRight:
                    lines.move(to: NSPoint(x: mx - 7 - offset, y: 7))
                    lines.line(to: NSPoint(x: mx - 7, y: 7 + offset))
                case .bottomLeft:
                    lines.move(to: NSPoint(x: 7 + offset, y: 7))
                    lines.line(to: NSPoint(x: 7, y: 7 + offset))
                case .topRight:
                    lines.move(to: NSPoint(x: mx - 7 - offset, y: my - 7))
                    lines.line(to: NSPoint(x: mx - 7, y: my - 7 - offset))
                case .topLeft:
                    lines.move(to: NSPoint(x: 7 + offset, y: my - 7))
                    lines.line(to: NSPoint(x: 7, y: my - 7 - offset))
                }
            }
            lines.stroke()
        }

        override func mouseDown(with event: NSEvent) {
            guard resizable, let window else { return }
            dragStart = (window.convertPoint(toScreen: event.locationInWindow), window.frame)
        }

        override func mouseDragged(with event: NSEvent) {
            guard resizable, let (point, frame) = dragStart, let window else { return }
            let mouse = window.convertPoint(toScreen: event.locationInWindow)
            let visible = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame
            let maxWidth = visible?.width ?? .greatestFiniteMagnitude
            let maxHeight = visible.map { frame.maxY - $0.minY } ?? .greatestFiniteMagnitude
            let minimum = ReviewSheetPresenter.minimum
            // Attached sheets expand symmetrically about the parent window's center.
            let width = max(minimum.width, min(maxWidth, frame.width + 2 * (mouse.x - point.x)))
            let height = max(minimum.height, min(maxHeight, frame.height + point.y - mouse.y))
            window.setFrame(NSRect(x: frame.midX - width / 2, y: frame.maxY - height,
                                   width: width, height: height), display: true)
        }

        override func mouseUp(with event: NSEvent) { dragStart = nil }
    }
}
