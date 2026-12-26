import AppKit
import SwiftUI
import LeogotoMemoKit

/// A checkmark denotes the current collection, including for cards that
/// still retain the ID of their original notebook while in Mastered.
struct CardDestinations: View {
    let books: [Notebook]
    var current: MemoCard?
    var includeMastered = true
    let choose: (UUID?) -> Void

    var body: some View {
        ForEach(books) { book in
            Button { choose(book.id) } label: {
                if let current, !current.mastered, current.bookID == book.id {
                    Label(book.displayTitle, systemImage: "checkmark")
                } else {
                    Text(book.displayTitle)
                }
            }
        }
        if books.isEmpty, let current {
            Button(T("默认素材本")) { choose(current.bookID) }
        }
        if includeMastered {
            Divider()
            Button { choose(nil) } label: {
                Label(T("已掌握"), systemImage: current?.mastered == true ? "checkmark" : "checkmark.seal")
            }
        }
    }
}

struct CardEditor: View {
    @EnvironmentObject private var store: MemoStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft: MemoCard
    @State private var batch: Bool
    @State private var batchFormat: BatchFormat
    @State private var deleting = false
    @State private var autoKind: Bool
    @State private var showTranslation = false
    @State private var showNotes = false
    @State private var showTitle: Bool
    @FocusState private var focus: Field?
    @State private var translation: Task<Void, Never>?
    @State private var confirmTranslation = false
    @State private var translationError: String?
    @State private var pendingMatch: MemoCard?
    @State private var addInterval = false
    @State private var showingNotesEditor = false
    @State private var showNoteHelp = false
    @State private var notesInput = ""
    @State private var intervalValue = ""
    @State private var reviewMatch: MemoCard?
    @State private var duplicateAlert = false
    private let existing: Bool
    private enum Field { case title, original, translation, notes }
    private static let minimum = NSSize(width: 700, height: 550)
    // Snapshot once per presentation. Recomputing while editing can undo a manual resize.
    @State private var initialSize: NSSize
    @State private var userResizing = false

    @MainActor
    private static func editorSize() -> NSSize {
        var parent = NSApp.keyWindow ?? NSApp.mainWindow
        while let owner = parent?.sheetParent ?? parent?.parent { parent = owner }
        guard let frame = parent?.frame else { return NSSize(width: 972, height: 700) }
        let sidebarWidth: CGFloat = 208
        return NSSize(width: max(minimum.width, frame.width - sidebarWidth),
                      height: max(minimum.height, frame.height))
    }

    private var hasOriginal: Bool {
        !draft.front.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    @MainActor
    init(card: MemoCard?, defaultBook: Notebook?, text: String = "") {
        _initialSize = State(initialValue: Self.editorSize())
        _draft = State(initialValue: card ?? MemoCard(bookID: defaultBook?.id ?? UUID(), front: text))
        existing = card != nil
        _batch = State(initialValue: card == nil && (text.contains("\t") || text.split(whereSeparator: \.isNewline).count > 1))
        _batchFormat = State(initialValue: BatchFormat.detect(text))
        _autoKind = State(initialValue: card == nil)
        let existingTitle = (card?.paragraphTitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        _showTitle = State(initialValue: !existingTitle.isEmpty)
    }

    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.height < 610
            VStack(spacing: compact ? 12 : 20) {
                VStack(alignment: .leading, spacing: compact ? 10 : 16) {
                    header(narrow: geometry.size.width < 720)
                    if !batch && !draft.mastered {
                        intervalStrip(narrow: geometry.size.width < 764)
                    }
                    if batch {
                        HStack(spacing: 12) {
                            Picker(T("批量添加"), selection: $batchFormat) {
                                Text(T("每行一条")).tag(BatchFormat.lines)
                                Text(T("空行分段")).tag(BatchFormat.paragraphs)
                            }.labelsHidden().pickerStyle(.segmented).fixedSize()
                            Text(batchFormat == .lines ? T("可用 Tab 分隔原文和译文") : T("段落内保留换行"))
                                .foregroundStyle(.secondary)
                        }
                        editor(.original, text: $draft.front, label: T("批量添加"))
                    } else {
                        fields(compact: compact, height: geometry.size.height)
                    }
                }
                .padding(compact ? 16 : 22)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .memoPanel(16)
                actions
            }
            .padding(.horizontal, compact ? 20 : 28)
            .padding(.top, compact ? 17 : 21)
            .padding(.bottom, compact ? 20 : 28)
        }
        // Sheets can use their fitting width instead of idealWidth during presentation.
        .frame(minWidth: userResizing ? Self.minimum.width : initialSize.width,
               idealWidth: initialSize.width,
               minHeight: Self.minimum.height, idealHeight: initialSize.height)
        .background(MemoTheme.canvas)
        .memoResizableSheet(minimum: Self.minimum)
        .memoResizeGrips(minimum: Self.minimum) { userResizing = true }
        .dismissOnOutsideClick()
        .defaultFocus($focus, .original)
        .onAppear {
            if !draft.mastered, !store.library.books.contains(where: { $0.id == draft.bookID }),
               let id = store.library.books.first?.id { draft.bookID = id }
        }
        .task(id: batch) {
            // Wait until the single or batch editor is in the window's responder chain.
            await Task.yield()
            if !Task.isCancelled { focus = .original }
        }
        .onChange(of: draft.front) { text in
            if autoKind { draft.kind = .infer(text) }
            cancelTranslation()
        }
        .onChange(of: draft.back) { _ in cancelTranslation() }
        .onDisappear { cancelTranslation() }
        .alert(T("删除这张卡片？"), isPresented: $deleting) {
            Button(T("删除"), role: .destructive) {
                if store.edit({ $0.cards.removeAll { $0.id == draft.id } }) { dismiss() }
            }
            Button(T("取消"), role: .cancel) {}
        }
        .dialogAllowsAppTermination()
        .alert(T("用 AI 翻译替换已有译文？"), isPresented: $confirmTranslation) {
            Button(T("AI 帮助")) { runTranslation() }
            Button(T("取消"), role: .cancel) {}
        }
        .dialogAllowsAppTermination()
        .alert(T("当前内容已经存在了"), isPresented: $duplicateAlert) {
            Button(T("确认"), role: .cancel) {}
            Button(T("去查看")) {
                guard let match = pendingMatch else { return }
                pendingMatch = nil
                duplicateAlert = false
                reviewMatch = match
            }
        } message: {
            if let match = pendingMatch {
                Text(match.title)
            }
        }
        .dialogAllowsAppTermination()
        .sheet(item: $reviewMatch) { match in
            CardEditor(card: match, defaultBook: nil).allowsAppTermination()
        }
    }

    private func header(narrow: Bool) -> some View {
        let book = store.library.books.first { $0.id == draft.bookID } ?? store.library.books.first
        let title = draft.mastered ? T("已掌握") : (book?.displayTitle ?? T("默认素材本"))
        return HStack(spacing: narrow ? 8 : 16) {
            Menu {
                CardDestinations(books: store.library.books, current: draft, includeMastered: !batch) { target in
                    draft.move(to: target, plan: store.library.plan)
                }
            } label: {
                Label(title, systemImage: draft.mastered ? "checkmark.seal.fill" : "book")
                    .lineLimit(1).truncationMode(.tail)
            }
            .tint(draft.mastered ? Color.green : .secondary)
            .frame(maxWidth: batch ? .infinity : (narrow ? 114 : 126), alignment: .leading)
            .disabled(batch && store.library.books.isEmpty)
            .help(title)

            if !batch {
                if draft.mastered {
                    CardStudyProgress(card: draft, plan: store.library.plan, inline: true)
                        .controlSize(narrow ? .small : .regular)
                } else {
                    Spacer()
                }
                Menu {
                    ForEach(MemoCard.Kind.allCases, id: \.self) { kind in
                        Button {
                            autoKind = false
                            draft.kind = kind
                        } label: {
                            if kind == draft.kind {
                                Label(kind.label, systemImage: "checkmark")
                            } else {
                                Text(kind.label)
                            }
                        }
                    }
                } label: {
                    Text(draft.kind.label)
                }
                .fixedSize()
            }
        }
        .menuStyle(.borderlessButton)
        .font(.system(size: 13, weight: .semibold))
        .tint(.secondary)
        .foregroundStyle(.secondary)
    }

    private func intervalStrip(narrow: Bool) -> some View {
        let plan = store.library.plan
        let days = draft.effectiveDays(in: plan)
        let active = draft.stageIndex(in: plan)
        return HStack(spacing: 8) {
            Text(T("间隔链")).foregroundStyle(.secondary).fixedSize()
            ScrollViewReader { reader in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(days.enumerated()), id: \.element) { offset, day in
                            let index = offset + 1
                            IntervalPill(day: day, completed: index < (active ?? 0), current: index == active,
                                         select: { progressSelect(index) }, remove: { removeInterval(day) })
                                .frame(minWidth: narrow ? 72 : 84).fixedSize().id(day)
                        }
                    }
                    .onAppear {
                        if let active, active > 0, active <= days.count {
                            reader.scrollTo(days[active - 1], anchor: .center)
                        }
                    }
                    .onChange(of: days) { [old = days] new in
                        if let added = new.first(where: { !old.contains($0) }) {
                            reader.scrollTo(added, anchor: .center)
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            Button { intervalValue = ""; addInterval = true } label: {
                Label(T("添加间隔"), systemImage: "plus")
            }.buttonStyle(.link).popover(isPresented: $addInterval) { intervalEditor }
        }
    }

    @ViewBuilder
    private func fields(compact: Bool, height: CGFloat) -> some View {
        let gap: CGFloat = compact ? 6 : 9
        let heading = Font.system(size: 14, weight: .semibold)
        VStack(alignment: .leading, spacing: gap) {
            if draft.kind == .paragraph && showTitle {
                HStack {
                    Text(T("标题")).font(heading)
                    Spacer()
                    Button {
                        removeTitle()
                    } label: {
                        Label(T("移除标题"), systemImage: "xmark.circle")
                            .font(heading)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                TextField(T("可选"), text: Binding(
                    get: { draft.paragraphTitle ?? "" },
                    set: { draft.paragraphTitle = $0 }
                ))
                .textFieldStyle(.plain)
                .font(heading)
                .focused($focus, equals: .title)
                .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 28)
                .background {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color(red: 0.108, green: 0.108, blue: 0.116))
                }
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(
                    focus == .title ? MemoTheme.accent : Color.white.opacity(0.14)))
            }
            HStack {
                Text(T("原文")).font(heading)
                Spacer()
                if draft.kind == .paragraph && !showTitle {
                    Button {
                        showTitle = true
                        focus = .title
                    } label: {
                        Label(T("添加标题"), systemImage: "plus")
                            .font(heading)
                            .foregroundStyle(MemoTheme.accent)
                    }
                    .buttonStyle(.plain)
                }
                if draft.kind == .paragraph {
                    Button {
                        notesInput = draft.readingNotes ?? ""
                        showingNotesEditor = true
                    } label: {
                        Label(T("添加备注"), systemImage: draft.readingNotes == nil ? "plus.circle" : "pencil.circle")
                    }
                    .buttonStyle(.plain).foregroundStyle(MemoTheme.accent)
                    .popover(isPresented: $showingNotesEditor) {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(spacing: 6) {
                                Text(T("备注")).font(.headline)
                                Button { showNoteHelp = true } label: {
                                    Image(systemName: "questionmark.circle")
                                        .font(.system(size: 12)).foregroundStyle(.secondary)
                                }.buttonStyle(.plain).help(T("查看说明"))
                            }
                            .popover(isPresented: $showNoteHelp, arrowEdge: .bottom) {
                                VStack(alignment: .leading, spacing: 10) {
                                    Text(T("备注添加格式")).font(.headline)
                                    Text(T("每项以英文单词或短语开头，用 ｜ 分隔各项。"))
                                    Text(verbatim: "mindfulness [ˈmaɪndflnəs] n. 警觉，正念 ｜ meditation [ˌmedɪˈteɪʃn] n. 冥想，沉思")
                                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                                    Text(T("变形或同族词可用双方括号标注多个候选：[[词1|词2|词3]]。"))
                                    Text(verbatim: "[[humanities|human|humanity]] [hjuːˈmænəti] n. 人类，人性")
                                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                                    Text(T("系统会自动匹配正文里该词第一次出现的位置，并识别词形变形（如 books 对应 book）。"))
                                        .font(.callout).foregroundStyle(.secondary)
                                }.frame(width: 320).padding(16)
                            }
                            TextEditor(text: $notesInput).font(.body).frame(height: 190)
                            HStack {
                                Spacer()
                                Button(T("取消")) { showingNotesEditor = false }
                                Button(T("完成")) {
                                    let raw = notesInput.trimmingCharacters(in: .whitespacesAndNewlines)
                                    draft.readingNotes = raw.isEmpty ? nil : raw
                                    showingNotesEditor = false
                                }.buttonStyle(.borderedProminent)
                            }
                        }.frame(width: 430).padding(18)
                    }
                }
            }
            editor(.original, text: $draft.front, label: T("原文"))
        }
        VStack(alignment: .leading, spacing: gap) {
            HStack {
                Button {
                    if focus == .translation { focus = nil }
                    showTranslation.toggle()
                } label: {
                    HStack(alignment: .center, spacing: 7) {
                        Image(systemName: "character.book.closed").imageScale(.small)
                        Text(T("释义"))
                        Image(systemName: showTranslation ? "chevron.down" : "chevron.right")
                            .imageScale(.small)
                    }
                    .font(.callout.weight(.medium))
                    .foregroundStyle(MemoTheme.accent)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Spacer()
                Button {
                    if draft.definition.isEmpty { runTranslation() }
                    else { confirmTranslation = true }
                } label: {
                    HStack(spacing: 6) {
                        if translation != nil { ProgressView().controlSize(.small) }
                        else { Image(systemName: "sparkles") }
                        Text(T("AI 帮助"))
                    }
                    .font(heading).foregroundStyle(MemoTheme.accent)
                    .frame(minHeight: 22).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!showTranslation || translation != nil)
            }
            if showTranslation {
                editor(.translation, text: $draft.back, label: T("释义"))
                    .frame(maxHeight: height * (showNotes ? 0.14 : 0.28))
            }
            if let translationError {
                Text(translationError).font(.caption).foregroundStyle(.red)
            }
        }
        Divider()
        VStack(alignment: .leading, spacing: gap) {
            collapsibleHeader(title: T("学习笔记"), systemImage: "lightbulb",
                              expanded: showNotes) {
                if focus == .notes { focus = nil }
                showNotes.toggle()
            }
            if showNotes {
                editor(.notes, text: Binding(get: { draft.memo ?? "" }, set: { draft.memo = $0 }),
                       label: T("学习笔记"), placeholder: T("在这里留下你的记录…"))
            }
        }
    }

    @ViewBuilder
    private func collapsibleHeader(title: String, systemImage: String, expanded: Bool,
                                   action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 7) {
                Image(systemName: systemImage).imageScale(.small)
                Text(title)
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

    private func editor(_ field: Field, text: Binding<String>, label: String,
                        placeholder: String = "") -> some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        let focused = focus == field
        return TextEditor(text: text)
            .scrollContentBackground(.hidden)
            .focused($focus, equals: field)
            .accessibilityLabel(label)
            .frame(maxWidth: .infinity, minHeight: 42, maxHeight: .infinity)
            .overlay(alignment: .topLeading) {
                if text.wrappedValue.isEmpty && !placeholder.isEmpty {
                    Text(placeholder).foregroundStyle(.secondary).padding(.horizontal, 5)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .font(.system(size: 16)).lineSpacing(4)
            .padding(.horizontal, 8).padding(.vertical, 10)
            .background {
                shape.fill(Color(red: 0.108, green: 0.108, blue: 0.116))
                    .onTapGesture { focus = field }
            }
            .overlay(shape.strokeBorder(focused ? MemoTheme.accent : Color.white.opacity(0.14),
                                        lineWidth: focused ? 1.5 : 1).allowsHitTesting(false))
    }

    private var actions: some View {
        let count = batch ? batchFormat.entries(in: draft.front).count : 0
        let addTitle = batch ? T("添加条目") + " (\(count))" : T("添加条目")
        return HStack(spacing: 12) {
            if existing {
                Button(role: .destructive) { deleting = true } label: {
                    Label(T("删除"), systemImage: "trash")
                }.buttonStyle(CardActionStyle(tint: .red))
            } else {
                Button {
                    cancelTranslation()
                    if draft.mastered { draft.move(to: draft.bookID, plan: store.library.plan) }
                    batch.toggle()
                } label: {
                    Label(batch ? T("单条添加") : T("批量添加"), systemImage: batch ? "square" : "square.stack")
                }.buttonStyle(CardActionStyle())
            }
            Button { dismiss() } label: {
                Label(T("取消"), systemImage: "xmark")
            }.buttonStyle(CardActionStyle()).keyboardShortcut(.cancelAction)
            Button { save() } label: {
                Label(existing ? T("保存") : addTitle, systemImage: existing ? "checkmark" : "plus")
            }
            .buttonStyle(CardActionStyle(tint: MemoTheme.accent))
            .keyboardShortcut(.return, modifiers: .command)
            .disabled((batch ? count == 0 : !hasOriginal) || translation != nil)
        }
    }

    private func cancelTranslation() {
        translation?.cancel()
        translation = nil
        translationError = nil
    }

    private func removeTitle() {
        draft.paragraphTitle = nil
        showTitle = false
        if focus == .title { focus = nil }
    }

    private func runTranslation() {
        let source = draft.front.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty, translation == nil else { return }
        translationError = nil
        translation = Task {
            do {
                let value = try await store.translate(text: source)
                guard !Task.isCancelled else { return }
                let translated = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if translated.isEmpty { translationError = T("模型未返回有效内容，请重试。") }
                else { draft.back = translated }
            } catch {
                guard !Task.isCancelled else { return }
                translationError = store.modelError(error)
            }
            translation = nil
        }
    }

    private func progressSelect(_ index: Int) {
        // Tap D0 again on a learned card to reset it back to a new word.
        if index == 0 && draft.started != nil {
            draft.resetToNew()
        } else {
            draft.applyStage(index, plan: store.library.plan)
        }
    }

    private func removeInterval(_ day: Int) {
        draft.setCustomDays(draft.effectiveDays(in: store.library.plan).filter { $0 != day })
    }

    private func confirmAddInterval() {
        let day = Int(intervalValue) ?? 0
        draft.setCustomDays(draft.effectiveDays(in: store.library.plan) + [day])
        addInterval = false
    }

    private var intervalEditor: some View {
        let day = Int(intervalValue) ?? 0
        let days = draft.effectiveDays(in: store.library.plan)
        let valid = (1...3650).contains(day) && !days.contains(day)
        return HStack {
            TextField(T("天"), text: $intervalValue).frame(width: 80)
            Button(T("添加")) { confirmAddInterval() }.keyboardShortcut(.defaultAction).disabled(!valid)
        }.padding()
    }

    private func save() {
        var card = draft
        card.front = card.front.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = card.paragraphTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        card.paragraphTitle = card.kind == .paragraph && !title.isEmpty ? title : nil
        card.back = card.back.trimmingCharacters(in: .whitespacesAndNewlines)
        if card.memoryNote.isEmpty { card.memo = nil }
        if !existing, !batch, let match = duplicate(for: card.front) {
            pendingMatch = match
            duplicateAlert = true
            return
        }
        if store.edit({ library in
            if library.books.isEmpty && !card.mastered {
                let first = Notebook(title: T("默认素材本"))
                library.books.append(first)
                card.bookID = first.id
            }
            if batch { library.addText(draft.front, to: card.bookID, format: batchFormat) }
            else if let index = library.cards.firstIndex(where: { $0.id == card.id }) { library.cards[index] = card }
            else { library.cards.insert(card, at: 0) }
        }) { dismiss() }
    }

    private func normalizedFront(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private func duplicate(for front: String) -> MemoCard? {
        let key = normalizedFront(front)
        guard !key.isEmpty else { return nil }
        return store.library.cards.first { normalizedFront($0.front) == key }
    }
}
