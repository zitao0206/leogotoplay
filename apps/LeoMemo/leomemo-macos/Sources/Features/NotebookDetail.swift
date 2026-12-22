import SwiftUI
import LeogotoMemoKit

/// nil 表示固定的「已掌握」分组。其余条目本始终按 ID 从资料库读取。
struct NotebookDetail: View {
    let bookID: UUID?

    @EnvironmentObject private var store: MemoStore
    @Environment(\.dismiss) private var dismiss
    @State private var editor: Editor?
    @State private var removal: Removal?
    @State private var renaming = false
    @State private var titleDraft = ""
    @State private var selecting = false
    @State private var selection = Set<UUID>()
    @FocusState private var focus: Field?
    @State private var resizer: ResizeGuard?
    private let minSheetSize = NSSize(width: 520, height: 360)

    private enum Field { case title }
    private struct Editor: Identifiable {
        let id = UUID()
        let card: MemoCard?
    }
    private enum Removal {
        case notebook(Notebook)
        case cards(Set<UUID>)

        var title: String {
            switch self {
            case .notebook: return T("删除素材本？")
            case .cards(let ids): return ids.count == 1 ? T("删除这张卡片？") : T("删除所选条目？")
            }
        }
    }

    private var book: Notebook? { store.library.books.first { $0.id == bookID } }
    private var isFixed: Bool { book == nil }

    var body: some View {
        let all = store.library.visibleCards(in: bookID)
        VStack(spacing: 0) {
            header
            Divider().overlay(MemoTheme.line)
            listSection(all: all, matches: all)
            Divider().overlay(MemoTheme.line)
            footer
        }
        .frame(minWidth: 520, maxWidth: .infinity, minHeight: 360, maxHeight: .infinity,
               alignment: .topLeading)
        .background(MemoTheme.canvas)
        .onAppear {
            applyResizable()
            resizer = ResizeGuard(min: minSheetSize)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { applyResizable() }
        }
        .onChange(of: focus) { if $0 != .title && renaming { finishRename() } }
        .sheet(item: $editor) { target in
            CardEditor(card: target.card, defaultBook: book)
        }
        .alert(removal?.title ?? "", isPresented: Binding(
            get: { removal != nil }, set: { if !$0 { removal = nil } }
        ), presenting: removal) { target in
            Button(T("删除"), role: .destructive) { remove(target) }
            Button(T("取消"), role: .cancel) {}
        } message: { target in
            switch target {
            case .notebook(let book):
                Text(book.displayTitle + " · " + T("本内所有卡片和学习进度将被删除。"))
            case .cards(let ids):
                Text(String(format: T("%d 条条目将被删除，不可恢复。"), ids.count))
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "rectangle.stack")
                .font(.system(size: 30, weight: .light))
            Text(T("暂无条目"))
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var header: some View {
        HStack(spacing: 13) {
            Button {
                if finishRename() { dismiss() }
            } label: {
                Image(systemName: "chevron.backward").font(.system(size: 13, weight: .semibold))
                    .frame(width: 38, height: 32)
                    .background(.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(MemoTheme.line))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain).help(T("素材本")).accessibilityLabel(T("素材本"))

            titleBlock
                .frame(maxWidth: .infinity, alignment: .leading)

            if !isFixed {
                Button {
                    guard finishRename() else { return }
                    editor = Editor(card: nil)
                } label: {
                    Label(T("添加"), systemImage: "plus")
                }
                .primaryAction().keyboardShortcut("n", modifiers: .command)
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 16)
    }

    private func listSection(all: [MemoCard], matches: [MemoCard]) -> some View {
        VStack(spacing: 0) {
            sectionBar(all: all, matches: matches)
            if matches.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(matches) { card in
                            NotebookEntryRow(card: card, selecting: selecting, selected: selection.contains(card.id),
                                             open: { activate(card) })
                        }
                    }
                    .padding(.horizontal, 20).padding(.vertical, 16)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func sectionBar(all: [MemoCard], matches: [MemoCard]) -> some View {
        HStack(spacing: 12) {
            Text(all.notebookSummary(showPending: !isFixed))
                .font(.system(size: 13, weight: .semibold)).monospacedDigit()
                .foregroundStyle(.secondary).lineLimit(1)
            Spacer()
            if selecting {
                selectionActions(matches)
            } else {
                Button(T("多选")) {
                    guard finishRename() else { return }
                    focus = nil
                    selecting = true
                }
                .buttonStyle(NotebookOutlineButton()).disabled(matches.isEmpty)
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Spacer()
            Button(T("取消")) { dismiss() }
                .buttonStyle(NotebookOutlineButton())
            if !isFixed {
                Button(role: .destructive) {
                    guard finishRename(), let book else { return }
                    removal = .notebook(book)
                } label: { Label(T("删除本子"), systemImage: "trash") }
                    .buttonStyle(NotebookOutlineButton(destructive: true))
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
    }

    @ViewBuilder private var titleBlock: some View {
        if let book {
            if renaming {
                HStack(spacing: 10) {
                    TextField(T("本子名称"), text: $titleDraft)
                        .textFieldStyle(.plain)
                        .font(.system(size: 18, weight: .bold))
                        .focused($focus, equals: .title)
                        .onAppear { focus = .title }
                        .onSubmit { finishRename() }
                        .overlay(alignment: .bottom) {
                            Rectangle().fill(MemoTheme.accent).frame(height: 1).offset(y: 2)
                        }
                    Button(T("完成")) { finishRename() }
                        .buttonStyle(.plain)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                }
            } else {
                Button { beginRename(book) } label: {
                    HStack(spacing: 6) {
                        Text(book.displayTitle).font(.system(size: 18, weight: .bold)).lineLimit(1)
                        Image(systemName: "pencil").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).help(T("编辑")).accessibilityHint(T("编辑"))
            }
        } else {
            Text(T("已掌握")).font(.system(size: 18, weight: .bold)).lineLimit(1)
        }
    }

    @ViewBuilder private func selectionActions(_ cards: [MemoCard]) -> some View {
        let allSelected = !cards.isEmpty && selection.count == cards.count
        Text(String(format: T("已选 %d"), selection.count))
            .font(.system(size: 13)).monospacedDigit().foregroundStyle(.secondary)
        Button(allSelected ? T("取消全选") : T("全选")) {
            selection = allSelected ? [] : Set(cards.map(\.id))
        }
        .buttonStyle(.plain).foregroundStyle(MemoTheme.accent)
        .keyboardShortcut("a", modifiers: .command)
        Button(T("删除"), role: .destructive) { removal = .cards(selection) }
            .buttonStyle(NotebookOutlineButton(destructive: true))
            .disabled(selection.isEmpty)
        Button(T("取消")) { endSelection() }.buttonStyle(NotebookOutlineButton())
    }

    private func beginRename(_ book: Notebook) {
        titleDraft = book.displayTitle
        renaming = true
    }

    @discardableResult
    private func finishRename() -> Bool {
        guard renaming, let book else { return true }
        let name = titleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty, name != book.displayTitle {
            guard store.edit({ library in
                guard let index = library.books.firstIndex(where: { $0.id == book.id }) else { return }
                library.books[index].title = name
                library.books[index].note = book.displayNote
                library.books[index].sampleTitle = nil
            }) else { return false }
        }
        renaming = false
        if focus == .title { focus = nil }
        return true
    }

    private func endSelection() {
        selecting = false
        selection.removeAll()
    }

    private func applyResizable() {
        guard let main = NSApp.mainWindow else { return }
        let all = NSApp.windows.filter { $0 !== main && $0.isVisible }
        for window in all {
            window.styleMask.insert(.resizable)
            window.contentMinSize = minSheetSize
            window.contentMaxSize = NSSize(width: 2400, height: 1600)
            window.isMovableByWindowBackground = true
        }
    }

    private func activate(_ card: MemoCard) {
        guard finishRename() else { return }
        if selecting {
            if !selection.insert(card.id).inserted { selection.remove(card.id) }
        } else {
            editor = Editor(card: card)
        }
    }

    private func remove(_ target: Removal) {
        switch target {
        case .notebook(let book):
            if store.edit({ $0.deleteBook(book.id) }) { dismiss() }
        case .cards(let ids):
            if store.edit({ $0.cards.removeAll { ids.contains($0.id) } }) { endSelection() }
        }
    }
}

private final class ResizeGuard {
    private let min: NSSize

    init(min: NSSize) {
        self.min = min
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(clamp),
                           name: NSWindow.didEndLiveResizeNotification, object: nil)
        center.addObserver(self, selector: #selector(clamp),
                           name: NSWindow.didResizeNotification, object: nil)
    }

    deinit { NotificationCenter.default.removeObserver(self) }

    @objc private func clamp() {
        guard let main = NSApp.mainWindow else { return }
        let targets = NSApp.windows.filter { $0 !== main && $0.isVisible }
        guard let primary = targets.max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }) else { return }
        primary.contentMinSize = min
        var frame = primary.frame
        frame.size.width = max(frame.size.width, min.width)
        frame.size.height = max(frame.size.height, min.height)
        primary.setFrame(frame, display: true, animate: false)
    }
}

private struct NotebookOutlineButton: ButtonStyle {
    var destructive = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let tint = destructive ? Color.red : Color.primary
        configuration.label
            .font(.system(size: 13, weight: .semibold)).lineLimit(1)
            .padding(.horizontal, 13).frame(minHeight: 34)
            .foregroundStyle(tint)
            .background(tint.opacity(configuration.isPressed ? 0.16 : (destructive ? 0.09 : 0.02)),
                        in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(tint.opacity(0.14)))
            .opacity(enabled ? 1 : 0.4)
    }
}

private struct NotebookEntryRow: View {
    let card: MemoCard
    let selecting: Bool
    let selected: Bool
    let open: () -> Void
    @State private var hovering = false

    private var status: (color: Color, label: String) {
        if card.mastered { return (.green, T("已掌握")) }
        if let due = card.due {
            return (.orange, due.formatted(date: .abbreviated, time: .omitted))
        }
        return (.blue, T("待学"))
    }

    var body: some View {
        let state = status
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        Button(action: open) {
            HStack(spacing: 12) {
                if selecting {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 17))
                        .foregroundStyle(selected ? MemoTheme.accent : Color.secondary)
                }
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
                Text(state.label).font(.caption).foregroundStyle(state.color)
                if !selecting {
                    Image(systemName: "chevron.right").font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 15).padding(.vertical, 13)
            .frame(minHeight: 58, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .background(shape.fill(hovering ? MemoTheme.surface : Color(red: 0.105, green: 0.11, blue: 0.12)))
        .overlay {
            if selected { shape.fill(MemoTheme.accent.opacity(0.09)).allowsHitTesting(false) }
        }
        .overlay(shape.strokeBorder(selected ? MemoTheme.accent.opacity(0.75) : Color.white.opacity(0.09))
            .allowsHitTesting(false))
        .onHover { hovering = $0 }
    }
}
