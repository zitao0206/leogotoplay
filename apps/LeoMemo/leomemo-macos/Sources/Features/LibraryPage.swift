import SwiftUI
import LeogotoMemoKit

private extension Notebook {
    var displayTitle: String { sampleTitle == true ? T(title) : title }
    var displayNote: String { sampleTitle == true ? T(note) : note }
}

private enum LibrarySheet: Identifiable {
    case book(Notebook?), edit(MemoCard?), source(URL), importFile(String)
    var id: String {
        switch self {
        case .book: return "book"
        case .edit: return "edit"
        case .source: return "source"
        case .importFile: return "import"
        }
    }
}

private enum DetailTarget: Identifiable {
    case book(UUID), mastered
    var id: String {
        switch self {
        case .book(let id): return "book-\(id.uuidString)"
        case .mastered: return "mastered"
        }
    }
}

struct LibraryPage: View {
    @EnvironmentObject private var store: MemoStore
    @State private var sheet: LibrarySheet?
    @State private var detail: DetailTarget?
    @State private var opened: Notebook?
    @State private var mastered = false
    @State private var deleteBook: Notebook?
    @State private var query = ""
    @State private var folder = FolderSource.restore()
    @State private var selMode = false
    @State private var selected = Set<UUID>()
    @State private var pendingBatchDelete = false
    @State private var bookName = ""

    var body: some View {
        ScrollView {
            overview.padding(24).frame(maxWidth: .infinity, alignment: .leading)
        }
        .sheet(item: $detail) { _ in
            contents.frame(width: 1040, height: 660)
        }
        .sheet(item: $sheet) { item in
            switch item {
            case .book(let book): BookEditor(book: book)
            case .edit(let card): CardEditor(card: card, defaultBook: opened)
            case .source(let url):
                FolderBrowser(folder: url) { text in sheet = .importFile(text) }
            case .importFile(let text): CardEditor(card: nil, defaultBook: opened, text: text)
            }
        }
        .alert(T("删除素材本？"), isPresented: Binding(get: { deleteBook != nil }, set: { if !$0 { deleteBook = nil } }),
               presenting: deleteBook) { book in
            Button(T("删除"), role: .destructive) {
                store.edit { $0.deleteBook(book.id) }
                backToOverview()
            }
            Button(T("取消"), role: .cancel) {}
        } message: { book in Text(book.displayTitle + " · " + T("本内所有卡片和学习进度将被删除。")) }
        .alert(T("删除所选条目？"), isPresented: $pendingBatchDelete) {
            Button(T("删除"), role: .destructive) {
                let ids = selected
                store.edit { $0.cards.removeAll { ids.contains($0.id) } }
                exitSelMode()
            }
            Button(T("取消"), role: .cancel) {}
        } message: {
            Text(String(format: T("%d 条条目将被删除，不可恢复。"), selected.count))
        }
    }

    @ViewBuilder private var overview: some View {
        Text(String(format: T("%d 个素材本 · 1 个固定分组"), store.library.books.count))
            .font(.callout).foregroundStyle(.secondary)
        Text(T("导入素材")).font(.headline)
        HStack(spacing: 14) {
            importOption("doc.on.clipboard", T("文本导入"), T("粘贴或逐个添加片段与对照")) { sheet = .edit(nil) }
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
            Button { sheet = .book(nil) } label: {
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
        let fresh = cards.filter { $0.started == nil }.count
        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Image(systemName: book == nil ? "checkmark.seal.fill" : "book.closed.fill")
                    .foregroundStyle(book == nil ? .green : MemoTheme.accent)
                Text(book?.displayTitle ?? T("已掌握")).font(.headline).lineLimit(1)
                Spacer()
                if book == nil { Text(T("固定")).memoBadge(.green) }
            }
            Text(book?.displayNote ?? T("毕业条目 · 不再复习")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Button {
                opened = book
                mastered = book == nil
                bookName = book?.title ?? ""
                query = ""
                exitSelMode()
                detail = book == nil ? .mastered : .book(book!.id)
            } label: {
                VStack(alignment: .leading, spacing: 9) {
                    Text(String(format: T("%d 条"), cards.count - fresh)
                         + (book == nil ? "" : String(format: T(" · %d 待学"), fresh)))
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
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
        }.padding(16).frame(height: 198, alignment: .top).memoPanel()
    }

    @ViewBuilder private var contents: some View {
        let all = store.library.visibleCards(in: opened?.id)
        let fresh = all.filter { $0.started == nil }.count
        let reviewed = all.count - fresh
        let cards = all.filter {
            query.isEmpty || $0.front.localizedCaseInsensitiveContains(query) || $0.back.localizedCaseInsensitiveContains(query)
        }
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Button { backToOverview() } label: {
                    Label(T("素材本"), systemImage: "chevron.left")
                }
                if mastered {
                    Text(T("已掌握")).font(.title2.bold())
                } else {
                    TextField("", text: $bookName)
                        .font(.title2.bold()).textFieldStyle(.plain).frame(maxWidth: 260)
                        .onChange(of: bookName) { _ in persistRename() }
                }
                Spacer()
                TextField(T("搜索"), text: $query).textFieldStyle(.roundedBorder).frame(width: 180)
                if !mastered {
                    Button(T("删除本子"), role: .destructive) { deleteBook = opened }
                    Button(T("添加")) { sheet = .edit(nil) }.primaryAction()
                }
            }
            HStack(spacing: 12) {
                statTile(all.count, T("条目总数"))
                statTile(reviewed, T("已复习"))
                statTile(fresh, T("待学习"))
            }
            HStack {
                Text(String(format: T("%d 条"), cards.count)).font(.headline)
                Spacer()
                if selMode {
                    Text(String(format: T("已选 %d"), selected.count)).foregroundStyle(.secondary)
                    Button(T("取消")) { exitSelMode() }
                    Button(T("删除"), role: .destructive) { pendingBatchDelete = true }
                        .disabled(selected.isEmpty)
                } else {
                    Button(T("多选")) { selMode = true }
                }
            }
            if cards.isEmpty { Text(T("暂无条目")).foregroundStyle(.secondary).padding() }
            LazyVStack(spacing: 8) {
                ForEach(cards) { card in
                    Button {
                        if selMode { toggle(card.id) } else { sheet = .edit(card) }
                    } label: {
                        HStack(spacing: 12) {
                            if selMode {
                                Image(systemName: selected.contains(card.id) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selected.contains(card.id) ? MemoTheme.accent : .secondary)
                            }
                            VStack(alignment: .leading, spacing: 5) {
                                Text(card.title).font(.headline).lineLimit(1)
                                Text(card.back).foregroundStyle(.secondary).lineLimit(2)
                            }
                            Spacer()
                            Text(card.kind.label).memoBadge(card.kind.color)
                            if card.mastered { Text(T("已掌握")).memoBadge(.green) }
                            else if let due = card.due { Text(due, style: .date).foregroundStyle(.secondary) }
                            else { Text(T("待学")).memoBadge(.blue) }
                            if !selMode { Image(systemName: "chevron.right").foregroundStyle(.secondary) }
                        }.padding(14).memoPanel().contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        }
    }

    private func backToOverview() {
        detail = nil
        opened = nil
        mastered = false
        query = ""
        bookName = ""
        exitSelMode()
    }

    private func persistRename() {
        guard let book = opened else { return }
        let name = bookName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        store.edit { lib in
            if let i = lib.books.firstIndex(where: { $0.id == book.id }) {
                lib.books[i].title = name
                lib.books[i].sampleTitle = nil
            }
        }
        opened = store.library.books.first(where: { $0.id == book.id })
    }

    private func statTile(_ value: Int, _ label: String) -> some View {
        VStack(spacing: 4) {
            Text("\(value)").font(.headline).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }.frame(minWidth: 84).padding(10).memoPanel(12)
    }

    private func exitSelMode() { selMode = false; selected = [] }

    private func toggle(_ id: UUID) {
        if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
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
    }
}

private struct CardEditor: View {
    @EnvironmentObject private var store: MemoStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft: MemoCard
    @State private var batch: Bool
    @State private var deleting = false
    @State private var autoKind: Bool
    let existing: Bool

    init(card: MemoCard?, defaultBook: Notebook?, text: String = "") {
        _draft = State(initialValue: card ?? MemoCard(bookID: defaultBook?.id ?? UUID(), front: text))
        existing = card != nil
        _batch = State(initialValue: text.contains("\t") || text.contains("\n\n"))
        _autoKind = State(initialValue: card == nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SheetHeader(existing ? T("编辑") : T("添加"))
            HStack {
                Picker(T("素材本"), selection: $draft.bookID) {
                    ForEach(store.library.books) { Text($0.displayTitle).tag($0.id) }
                    if store.library.books.isEmpty { Text(T("默认素材本")).tag(draft.bookID) }
                }
                if !batch {
                    Picker("", selection: $draft.kind) {
                        ForEach(MemoCard.Kind.allCases, id: \.self) { Text($0.label).tag($0) }
                    }.labelsHidden().frame(width: 115).onChange(of: draft.kind) { kind in
                        if kind != .infer(draft.front) { autoKind = false }
                    }
                }
            }
            if existing { progressBlock }
            if !existing { Toggle(T("批量添加"), isOn: $batch) }
            Text(batch ? T("空行分隔片段，或每行使用 Tab 分隔原文和译文") : T("原文片段")).font(.headline)
            TextEditor(text: $draft.front).font(.body).padding(8).memoPanel(9)
                .onChange(of: draft.front) { if autoKind { draft.kind = .infer($0) } }
            if !batch {
                Text(T("译文 / 要点（可选）")).font(.headline)
                TextEditor(text: $draft.back).font(.body).padding(8).memoPanel(9)
                Text(T("记忆要点（可选）")).font(.headline)
                TextEditor(text: memoBinding).font(.body).padding(8).memoPanel(9).frame(minHeight: 56)
            }
            HStack {
                if existing {
                    Button(T("删除"), role: .destructive) { deleting = true }
                    if draft.mastered {
                        Button(T("重新学习")) { if store.edit({ $0.restart(draft.id) }) { dismiss() } }
                    } else {
                        Button(T("标记已掌握")) { if store.edit({ $0.markMastered(draft.id) }) { dismiss() } }
                    }
                }
                Spacer()
                Button(T("取消")) { dismiss() }
                Button(existing ? T("保存") : T("添加")) { save() }.primaryAction()
                    .disabled(draft.front.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24).frame(width: 555, height: 560)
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
    }

    private var memoBinding: Binding<String> {
        Binding(get: { draft.memo ?? "" },
                set: { draft.memo = $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 })
    }

    @ViewBuilder private var progressBlock: some View {
        let days = store.library.plan.days
        let total = max(1, days.count)
        let level = draft.mastered ? total : (draft.started == nil ? 0 : min(total, draft.step + 1))
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(T("目前进度")).font(.headline)
                Spacer()
                Text(statusLabel(days: days, total: total, level: level))
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                ForEach(Array(days.enumerated()), id: \.offset) { index, day in
                    progressNode("D\(day)", on: index < level,
                                 current: !draft.mastered && draft.started != nil && index == draft.step)
                    if index < days.count - 1 {
                        Image(systemName: "arrow.right").font(.caption2).foregroundStyle(.tertiary)
                    }
                }
            }
            if let due = draft.due, !draft.mastered {
                Text(String(format: T("下次复习：%@"), due.formatted(date: .abbreviated, time: .omitted)))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(14).memoPanel(12)
    }

    private func progressNode(_ title: String, on: Bool, current: Bool) -> some View {
        Text(title).font(.caption.weight(.semibold)).monospacedDigit()
            .padding(.horizontal, 10).padding(.vertical, 6)
            .foregroundStyle(on ? .green : .secondary)
            .background(on ? Color.green.opacity(0.14) : Color.white.opacity(0.06), in: Capsule())
            .overlay(Capsule().strokeBorder(current ? MemoTheme.accent : MemoTheme.line))
    }

    private func statusLabel(days: [Int], total: Int, level: Int) -> String {
        if draft.mastered { return T("已掌握") }
        if draft.started == nil { return T("待学习") }
        if level >= total { return T("走完本轮 · 待毕业") }
        return String(format: T("第 %d / %d 轮 · 下次 D%d 复习"), level, total, days[draft.step])
    }

    private func save() {
        var card = draft
        card.front = card.front.trimmingCharacters(in: .whitespacesAndNewlines)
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
