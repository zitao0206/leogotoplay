import SwiftUI
import LeogotoMemoKit

extension Notebook {
    var displayTitle: String { sampleTitle == true ? T(title) : title }
    var displayNote: String { sampleTitle == true ? T(note) : note }
}

extension Array where Element == MemoCard {
    func notebookSummary(showPending: Bool) -> String {
        let total = String(format: T("%d 条"), count)
        guard showPending else { return total }
        let pending = lazy.filter { !$0.mastered && $0.started == nil }.count
        return total + String(format: T(" · %d 待学"), pending)
    }
}

private enum LibrarySheet: Identifiable {
    case book, detail(UUID?), add, source(URL), importFile(String)

    var id: String {
        switch self {
        case .book: return "book"
        case .detail(let id): return id?.uuidString ?? "mastered"
        case .add: return "add"
        case .source: return "source"
        case .importFile: return "import"
        }
    }
}

struct LibraryPage: View {
    @EnvironmentObject private var store: MemoStore
    @State private var sheet: LibrarySheet?
    @State private var folder = FolderSource.restore()

    var body: some View {
        ScrollView {
            overview.padding(24).frame(maxWidth: .infinity, alignment: .leading)
        }
        .sheet(item: $sheet) { item in
            switch item {
            case .book: BookEditor(book: nil).allowsAppTermination()
            case .detail(let id): NotebookDetail(bookID: id).allowsAppTermination()
            case .add: CardEditor(card: nil, defaultBook: nil).allowsAppTermination()
            case .source(let url):
                FolderBrowser(folder: url) { text in sheet = .importFile(text) }
                    .allowsAppTermination()
            case .importFile(let text): CardEditor(card: nil, defaultBook: nil, text: text).allowsAppTermination()
            }
        }
    }

    @ViewBuilder private var overview: some View {
        Text(String(format: T("%d 个素材本 · 1 个固定分组"), store.library.books.count))
            .font(.callout).foregroundStyle(.secondary)
        Text(T("导入素材")).font(.headline)
        HStack(spacing: 14) {
            importOption("doc.on.clipboard", T("文本导入"), T("粘贴或逐个添加片段与对照")) { sheet = .add }
            importOption("folder", T("本地导入"), T("指定本地文本素材文件夹，随用随取")) {
                if let folder { sheet = .source(folder) } else { bindFolder() }
            }
        }
        HStack {
            VStack(alignment: .leading, spacing: 5) {
                Text(T("本地素材源")).font(.headline)
                Text(folder?.lastPathComponent ?? T("未绑定文件夹；选择后 App 随用随取，不整库导入"))
                    .font(.callout).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer()
            if let folder {
                Button(T("浏览")) { sheet = .source(folder) }
                Button(T("解绑")) { FolderSource.clear(); self.folder = nil }
            }
            Button(T("选择文件夹")) { bindFolder() }
        }.padding(16).memoPanel()
        HStack {
            Text(T("素材本")).font(.headline)
            Spacer()
            Button { sheet = .book } label: {
                Label(T("新建本子"), systemImage: "plus")
            }.primaryAction()
        }
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 285), spacing: 14)], spacing: 14) {
            ForEach(store.library.books) { book in bookPanel(book) }
            bookPanel(nil)
        }
    }

    private func importOption(_ icon: String, _ title: String, _ note: String,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.title2).foregroundStyle(MemoTheme.accent)
                    .frame(width: 40, height: 40).background(MemoTheme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 11))
                VStack(alignment: .leading, spacing: 6) {
                    Text(title).font(.headline)
                    Text(note).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.secondary)
            }.padding(16).frame(maxWidth: .infinity, minHeight: 92).memoPanel().contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func bookPanel(_ book: Notebook?) -> some View {
        let cards = store.library.visibleCards(in: book?.id)
        return Button { sheet = .detail(book?.id) } label: {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Image(systemName: book == nil ? "checkmark.seal.fill" : "book.closed.fill")
                        .foregroundStyle(book == nil ? .green : MemoTheme.accent)
                    Text(book?.displayTitle ?? T("已掌握")).font(.headline).lineLimit(1)
                    Spacer()
                    if book == nil { Text(T("固定")).memoBadge(.green) }
                }
                Text(book?.displayNote ?? T("毕业条目 · 不再复习")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Text(cards.notebookSummary(showPending: book != nil))
                    .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                Divider()
                ForEach(cards.prefix(3)) { card in
                    HStack {
                        Text(card.title).lineLimit(1).foregroundStyle(card.mastered ? Color.green : .primary)
                        Spacer()
                        Text(card.back).lineLimit(1).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(16).frame(maxWidth: .infinity, minHeight: 198, maxHeight: 198, alignment: .topLeading)
            .memoPanel().contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func bindFolder() {
        do {
            if let url = try FolderSource.choose() { folder = url; sheet = .source(url) }
        } catch { store.message = T("无法打开文件夹，请重新选择。") }
    }
}

private struct BookEditor: View {
    @EnvironmentObject private var store: MemoStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Notebook
    init(book: Notebook?) {
        var value = book ?? Notebook(title: "")
        value.title = value.displayTitle
        value.note = value.displayNote
        value.sampleTitle = nil
        _draft = State(initialValue: value)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SheetHeader(T("素材本"))
            TextField(T("本子名称"), text: $draft.title)
            TextField(T("简介（可选）"), text: $draft.note)
            HStack {
                Spacer()
                Button(T("取消")) { dismiss() }
                Button(T("保存")) {
                    draft.title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
                    if store.edit({ lib in
                        if let i = lib.books.firstIndex(where: { $0.id == draft.id }) { lib.books[i] = draft }
                        else { lib.books.append(draft) }
                    }) { dismiss() }
                }.primaryAction().keyboardShortcut(.defaultAction)
                    .disabled(draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.textFieldStyle(.roundedBorder).padding(24).frame(width: 420)
        .dismissOnOutsideClick()
    }
}

struct CardEditor: View {
    @EnvironmentObject private var store: MemoStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft: MemoCard
    @State private var batch: Bool
    @State private var deleting = false
    @State private var autoKind: Bool
    @State private var showNotes = true
    @State private var translating = false
    @State private var translationFailed = false
    let existing: Bool

    init(card: MemoCard?, defaultBook: Notebook?, text: String = "") {
        _draft = State(initialValue: card ?? MemoCard(bookID: defaultBook?.id ?? UUID(), front: text))
        existing = card != nil
        _batch = State(initialValue: text.contains("\t") || text.contains("\n\n"))
        _autoKind = State(initialValue: card == nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Picker(T("素材本"), selection: $draft.bookID) {
                    ForEach(store.library.books) { Text($0.displayTitle).tag($0.id) }
                    if store.library.books.isEmpty { Text(T("默认素材本")).tag(draft.bookID) }
                }.labelsHidden()
                if !batch {
                    CardStudyProgress(card: draft, plan: store.library.plan, inline: true, onSelect: progressSelect)
                    Spacer()
                    Picker("", selection: $draft.kind) {
                        ForEach(MemoCard.Kind.allCases, id: \.self) { Text($0.label).tag($0) }
                    }.labelsHidden().onChange(of: draft.kind) { kind in
                        if kind != .infer(draft.front) { autoKind = false }
                    }
                }
            }

            if batch {
                Text(T("空行分隔片段，或每行使用 Tab 分隔原文和译文")).font(.headline)
                TextEditor(text: $draft.front).font(.body).padding(8).memoPanel(9)
                    .frame(minHeight: 128)
                    .onChange(of: draft.front) { if autoKind { draft.kind = .infer($0) } }
            } else {
                Text(T("英文原文")).font(.headline)
                TextEditor(text: $draft.front).font(.body).padding(12)
                    .editorField(border: MemoTheme.accent)
                    .frame(minHeight: 80)
                    .onChange(of: draft.front) { if autoKind { draft.kind = .infer($0) } }

                HStack {
                    Text(T("中文译文（可选）")).font(.headline)
                    Spacer()
                    Button { Task { await runTranslation() } } label: {
                        if translating {
                            ProgressView().controlSize(.small)
                        } else {
                            Label(T("AI 翻译"), systemImage: "sparkles")
                        }
                    }
                    .buttonStyle(.plain).foregroundStyle(MemoTheme.accent)
                    .disabled(draft.front.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || translating)
                }
                TextEditor(text: backBinding).font(.body).padding(12)
                    .editorField(border: EditorField.line)
                    .frame(minHeight: 60)
                if translationFailed {
                    Text(T("翻译失败，请检查云端 Key")).font(.caption).foregroundStyle(.red)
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
                    .buttonStyle(.plain)
                    .help(showNotes ? T("隐藏记忆要点") : T("显示记忆要点"))
                }
                if showNotes {
                    ZStack(alignment: .topLeading) {
                        if (draft.memo ?? "").isEmpty {
                            Text(T("添加关键词、搭配或用法…"))
                                .foregroundStyle(.secondary).padding(12)
                        }
                        TextEditor(text: memoBinding).font(.body).padding(12)
                    }
                    .editorField(border: EditorField.line)
                    .frame(minHeight: 96)
                }
            }

            HStack(spacing: 12) {
                if existing {
                    Button(T("删除"), role: .destructive) { deleting = true }
                } else {
                    Button { batch.toggle() } label: {
                        Label(T("批量添加"), systemImage: "square.stack")
                            .frame(maxWidth: .infinity, minHeight: 42)
                    }.buttonStyle(EditorSecondaryButton())
                }
                Button { save() } label: {
                    if existing {
                        Text(T("保存"))
                    } else {
                        Label(T("添加条目"), systemImage: "plus")
                    }
                }
                .primaryAction()
                .frame(maxWidth: .infinity, minHeight: 42)
                .disabled(draft.front.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button { dismiss() } label: {
                    Label(T("取消"), systemImage: "xmark")
                        .frame(maxWidth: .infinity, minHeight: 42)
                }.buttonStyle(EditorSecondaryButton())
            }
        }
        .padding(24).frame(width: 555, height: 560)
        .dismissOnOutsideClick()
        .onAppear {
            if !store.library.books.contains(where: { $0.id == draft.bookID }),
               let id = store.library.books.first?.id { draft.bookID = id }
        }
        .alert(T("删除这张卡片？"), isPresented: $deleting) {
            Button(T("删除"), role: .destructive) {
                if store.edit({ $0.cards.removeAll { $0.id == draft.id } }) { dismiss() }
            }
            Button(T("取消"), role: .cancel) {}
        }
        .dialogAllowsAppTermination()
    }

    private var backBinding: Binding<String> {
        Binding(get: { draft.back },
                set: { draft.back = $0.trimmingCharacters(in: .whitespacesAndNewlines) })
    }

    private var memoBinding: Binding<String> {
        Binding(get: { draft.memo ?? "" },
                set: { draft.memo = $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 })
    }

    private func progressSelect(_ index: Int) {
        // Tap D0 again on a learned card to reset it back to a new word.
        if index == 0 && draft.started != nil {
            draft.resetToNew()
        } else {
            draft.applyStage(index, plan: store.library.plan)
        }
    }

    private func runTranslation() async {
        let source = draft.front.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty, !translating else { return }
        translating = true
        translationFailed = false
        do {
            let value = try await store.translate(text: source)
            draft.back = value.trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            translationFailed = true
        }
        translating = false
    }

    private func save() {
        var card = draft
        card.front = card.front.trimmingCharacters(in: .whitespacesAndNewlines)
        card.back = card.back.trimmingCharacters(in: .whitespacesAndNewlines)
        if store.edit({ library in
            if library.books.isEmpty {
                let first = Notebook(title: T("默认素材本"))
                library.books.append(first)
                card.bookID = first.id
            }
            if batch { library.addText(card.front, to: card.bookID) }
            else if let index = library.cards.firstIndex(where: { $0.id == card.id }) { library.cards[index] = card }
            else { library.cards.append(card) }
        }) { dismiss() }
    }
}

private enum EditorField {
    static let fill = Color(red: 0.10, green: 0.098, blue: 0.106)
    static let line = Color.white.opacity(0.16)
    static let radius: CGFloat = 12
}

private extension View {
    func editorField(border: Color) -> some View {
        background(EditorField.fill, in: RoundedRectangle(cornerRadius: EditorField.radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: EditorField.radius, style: .continuous).strokeBorder(border))
    }
}

private struct EditorSecondaryButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: ButtonStyleConfiguration) -> some View {
        configuration.label.font(.headline).foregroundStyle(.secondary)
            .background(Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
            .opacity(!enabled ? 0.4 : configuration.isPressed ? 0.7 : 1)
    }
}

extension MemoCard {
    var definition: String { back.trimmingCharacters(in: .whitespacesAndNewlines) }
    var memoryNote: String { (memo ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }

    func roundLabel(in plan: StudyPlan, includeNextDay: Bool = false) -> String {
        if mastered { return T("已掌握") }
        if started == nil { return T("待学习") }
        if step == 0 { return T("已学 · 待进入循环") }
        guard plan.days.indices.contains(step) else { return T("走完本轮 · 待毕业") }
        if includeNextDay {
            return String(format: T("第 %d / %d 轮 · 下次 D%d 复习"), step, plan.days.count, plan.days[step])
        }
        return String(format: T("第 %d / %d 轮"), step, plan.days.count)
    }
}

struct CardStudyProgress: View {
    let card: MemoCard
    let plan: StudyPlan
    var inline = false
    var onSelect: ((Int) -> Void)? = nil

    private var editable: Bool { onSelect != nil }

    var body: some View {
        if inline {
            track
        } else {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text(T("目前进度")).font(.headline)
                    Spacer()
                    Text(card.roundLabel(in: plan, includeNextDay: true)).font(.callout.weight(.medium))
                }.lineLimit(1)
                track
                if let due = card.due, !card.mastered {
                    Text(dueLabel(due)).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func dueLabel(_ date: Date) -> String {
        String(format: T("下次复习：%@"), date.formatted(date: .abbreviated, time: .omitted))
    }

    private var track: some View {
        let days = plan.stageDays
        let rawIndex = card.stageIndex(in: plan)
        // A never-studied card has no active stage yet: D0 stays gray instead of
        // being marked as the current stage.
        let activeIndex: Int? = card.started == nil ? nil : rawIndex
        let currentDay = activeIndex.map { days[$0] }
        return ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(Array(days.enumerated()), id: \.offset) { index, day in
                        if day != 0 {
                            Image(systemName: "arrow.right").font(.caption2).foregroundStyle(.tertiary)
                        }
                        let lit = card.mastered || (activeIndex != nil && day < (currentDay ?? 0))
                        let node = progressNode("D\(day)", on: lit,
                                                current: index == activeIndex)
                        if let onSelect {
                            Button { onSelect(index) } label: { node }
                                .buttonStyle(.plain).id(day)
                        } else {
                            node.id(day)
                        }
                    }
                }
            }
            .onAppear {
                let target = currentDay ?? (card.started == nil ? days.first : days.last)
                if let target { reader.scrollTo(target, anchor: .center) }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func progressNode(_ title: String, on: Bool, current: Bool) -> some View {
        let color = current ? MemoTheme.accent : (on ? Color.green : .secondary)
        return Text(title).font(.caption.weight(.semibold)).monospacedDigit()
            .padding(.horizontal, 8).padding(.vertical, 6)
            .foregroundStyle(color)
            .background(color.opacity(current || on ? 0.14 : 0.06), in: Capsule())
            .overlay(Capsule().strokeBorder(current ? MemoTheme.accent : MemoTheme.line))
            .accessibilityAddTraits(current ? .isSelected : [])
    }
}
