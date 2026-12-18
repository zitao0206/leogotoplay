import AppKit
import UniformTypeIdentifiers
import LeogotoPoolKit
import SwiftUI

/// 主窗口：可调宽的模块栏 + 内容。
struct PoolRootView: View {
    @EnvironmentObject private var state: PoolAppState
    @Environment(\.openWindow) private var openWindow
    /// 侧栏折叠态与会话一起留下，和 LeoCool 的侧栏开关一致。
    @AppStorage("pool.rail.collapsed") private var railCollapsed = false
    /// 栏宽也持久化：下次打开仍是用户拖出来的布局。
    @AppStorage("pool.rail.width") private var railWidth = Double(PoolTheme.railWidth + 4)
    @AppStorage("pool.tree.width") private var treeWidth = Double(PoolTheme.treeWidth)

    var body: some View {
        VStack(spacing: 0) {
            if state.folderAccess.needsAuthorization {
                PoolFolderGate()
            } else {
                HStack(spacing: 0) {
                    if !railCollapsed {
                        // LeoCool 的侧栏是一块浮起来的圆角面板，不贴窗口边。
                        PoolRail(collapsed: $railCollapsed, width: railWidth)
                            .padding(.leading, 6)
                            .padding(.trailing, 8)
                            .padding(.top, 6)
                            .padding(.bottom, 10)
                            .transition(.move(edge: .leading).combined(with: .opacity))
                        PoolResizeHandle(width: $railWidth, range: 160...300)
                            .padding(.vertical, 14)
                    }
                    content
                        .background(PoolTheme.canvas)
                }
                .background(PoolTheme.windowBackdrop)
            }
        }
        .frame(minWidth: 1_150, minHeight: 680)
        .ignoresSafeArea(.container, edges: .top)
        .background(
            PoolTrafficLightInset(horizontal: 14, vertical: 9)
        )
        .navigationTitle(state.route.title)
        .task { await state.start() }
        .overlay(alignment: .topLeading) {
            // 收起后侧栏本身没了，按钮浮到红绿灯右侧，随时能再展开。
            if railCollapsed {
                PoolRailToggle(collapsed: $railCollapsed)
                    .padding(.leading, 72)
                    .padding(.top, -24)
            }
        }
        .overlay(alignment: .bottom) { toastView }
        .alert(
            "建立连接",
            isPresented: Binding(
                get: { state.sync.pendingPairRequest != nil },
                set: { if !$0 { state.sync.resolvePendingPairRequest(accept: false) } }
            ),
            presenting: state.sync.pendingPairRequest
        ) { _ in
            Button("确认") { state.sync.resolvePendingPairRequest(accept: true) }
            Button("拒绝", role: .cancel) { state.sync.resolvePendingPairRequest(accept: false) }
        } message: { request in
            Text("\(request.deviceName) 想要与你建立连接")
        }
        .alert("给设备改名", isPresented: Binding(
            get: { state.renamingDeviceID != nil },
            set: { if !$0 { state.renamingDeviceID = nil } }
        )) {
            TextField("设备名称", text: $state.renameDeviceDraft)
            Button("取消", role: .cancel) { state.renamingDeviceID = nil }
            Button("保存") { state.commitRenameDevice() }
        } message: {
            Text("只在本机生效：列表里显示新名字，它发来的文件会落在 Accept/<新名字>/，对端自己改名也盖不掉。")
        }
    }

    @ViewBuilder
    private var content: some View {
        switch state.route {
        case .pool:
            HStack(spacing: 0) {
                PoolTreePane(width: treeWidth)
                    .padding(.top, 10)
                    .padding(.bottom, 10)
                PoolResizeHandle(width: $treeWidth, range: 150...340)
                    .padding(.vertical, 10)
                PoolWorkspacePane()
                    // 标题栏已让出：内容自己留出与红绿灯平齐的顶部留白。
                    .padding(.top, 30)
            }
            .background(PoolTheme.canvas)
        case .devices:
            PoolDevicesPane()
                .padding(.top, 30)
        case .settings:
            PoolSettingsView(embedded: true)
                .padding(.top, 30)
        }
    }

    @ViewBuilder
    private var toastView: some View {
        if let toast = state.toast {
            Text(toast)
                .font(.system(size: 12))
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(.regularMaterial, in: Capsule())
                .padding(.bottom, 18)
                .transition(.opacity)
                .task(id: toast) {
                    try? await Task.sleep(nanoseconds: 2_800_000_000)
                    state.toast = nil
                }
        }
    }
}

/// Pool 的第三栏：同一台设备，要么看文件，要么和它说话。
///
/// 顶部 `Deliver Files / Accept Files / Message` 同级切换；
/// 设备是谁由第二栏决定，这里不再选一次。
struct PoolWorkspacePane: View {
    @EnvironmentObject private var state: PoolAppState

    var body: some View {
        VStack(spacing: 0) {
            boardTabs

            Rectangle()
                .fill(PoolTheme.hairline)
                .frame(height: 1)

            switch state.boardTab {
            case .deliver:
                PoolOutboxPane()
            case .accept:
                PoolInboxPane()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(PoolTheme.canvas)
    }

    private var boardTabs: some View {
        HStack(spacing: 0) {
            HStack(spacing: 4) {
                ForEach(PoolBoardTab.allCases) { tab in
                    boardTabButton(tab)
                }
            }

            Spacer(minLength: 12)
        }
        .padding(.horizontal, 14)
        .frame(height: 42)
        .background(PoolTheme.canvas)
    }

    private func boardTabButton(_ tab: PoolBoardTab) -> some View {
        let selected = state.boardTab == tab
        let unread = tab == .accept ? state.hasUnreadMessages : false
        return Button {
            state.selectBoardTab(tab)
        } label: {
            HStack(spacing: 5) {
                Text(PoolBoardTabTitle(tab))
                    .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                if unread {
                    Circle()
                        .fill(PoolTheme.danger)
                        .frame(width: 6, height: 6)
                }
            }
            .foregroundStyle(selected ? Color.primary : Color.secondary)
            .padding(.horizontal, 6)
            .frame(height: 42)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(selected ? PoolTheme.accent : Color.clear)
                    .frame(height: 2)
                    .clipShape(Capsule())
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(helpText(for: tab))
    }

    private func helpText(for tab: PoolBoardTab) -> String {
        switch tab {
        case .deliver: return PoolL("待发送的文字和文件，设备上线后自动发出")
        case .accept: return PoolL("这台设备送来的文字和文件")
        }
    }
}

/// 侧栏折叠开关：图标与 LeoCool 一致，无底色，悬停时显示提示。
struct PoolRailToggle: View {
    @Binding var collapsed: Bool

    var body: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.18)) { collapsed.toggle() }
        } label: {
            Image(systemName: "sidebar.left")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 26, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(PoolL(collapsed ? "展开侧栏" : "收起侧栏"))
    }
}

/// 可拖动的栏间分隔：1px 细线 + 7pt 透明命中区，悬停时换成左右拉伸光标。
private struct PoolResizeHandle: View {
    @Binding var width: Double
    let range: ClosedRange<Double>

    @State private var dragStartWidth: Double?
    @State private var hovering = false

    private var active: Bool { hovering || dragStartWidth != nil }

    var body: some View {
        ZStack {
            Color.clear
            Rectangle()
                .fill(active ? PoolTheme.accent.opacity(0.75) : PoolTheme.hairline)
                .frame(width: active ? 1.5 : 1)
        }
        .frame(width: 7)
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .onHover { inside in
            hovering = inside
            if inside {
                NSCursor.resizeLeftRight.set()
            } else {
                NSCursor.arrow.set()
            }
        }
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if dragStartWidth == nil { dragStartWidth = width }
                    let start = dragStartWidth ?? width
                    width = min(max(start + value.translation.width, range.lowerBound), range.upperBound)
                }
                .onEnded { _ in
                    dragStartWidth = nil
                    if hovering { NSCursor.resizeLeftRight.set() } else { NSCursor.arrow.set() }
                }
        )
        .accessibilityLabel(PoolL("拖动调整栏宽"))
        .help(PoolL("拖动调整栏宽"))
    }
}

/// 最左的模块栏，结构对齐 LeoCool：顶部应用名，下面是带图标和文字的整行入口。
struct PoolRail: View {
    @EnvironmentObject private var state: PoolAppState
    @Binding var collapsed: Bool
    var width: CGFloat = PoolTheme.railWidth + 4

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            // 与红绿灯同一行：右侧放折叠按钮，和 LeoCool 的侧栏开关同位置。
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                PoolRailToggle(collapsed: $collapsed)
            }
            .padding(.horizontal, 8)
            .padding(.top, 14)

            Text("LEODROP")
                .font(.system(size: 11, weight: .bold))
                .kerning(0.5)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.top, 4)
                .padding(.bottom, 6)

            ForEach(PoolRoute.allCases) { route in
                railButton(route)
            }
            .offset(x: 5, y: 5)

            Spacer(minLength: 8)
        }
        .padding(.leading, 4)
        .frame(width: width)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(PoolTheme.sidebarBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(PoolTheme.sidebarBorder, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func railButton(_ route: PoolRoute) -> some View {
        let selected = state.route == route
        let showsBadge = route == .pool
            && (state.hasUnreadPoolFiles || state.hasUnreadMessages)
        return Button {
            state.open(route)
        } label: {
            HStack(spacing: 9) {
                Image(systemName: route.systemImage)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(selected ? Color.primary : PoolTheme.accent)
                    .frame(width: 20)
                    .overlay(alignment: .topTrailing) {
                        if showsBadge {
                            Circle()
                                .fill(PoolTheme.danger)
                                .frame(width: 7, height: 7)
                                .overlay(Circle().stroke(PoolTheme.sidebarBackground, lineWidth: 1.5))
                                .offset(x: 3, y: -3)
                        }
                    }
                Text(route.title)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.primary)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selected
                          ? Color(nsColor: .unemphasizedSelectedContentBackgroundColor)
                          : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 6)
    }
}

/// 沙盒下拿不到 `~/LeoPool/Share` 时的引导页。
struct PoolFolderGate: View {
    @EnvironmentObject private var state: PoolAppState

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "folder.badge.questionmark")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(PoolTheme.accent)
            Text("先给池子一个目录")
                .font(.system(size: 17, weight: .semibold))
            Text(state.folderAccess.lastError ?? PoolL("需要一个可以被读写的位置来放池子。"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            Button(PoolL("选择目录…")) {
                state.folderAccess.chooseFolder()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            Text("选好之后需要重新打开一次窗口。Mac 上通常选 ~/LeoPool/Accept；Share 已收进 App 内部。")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - 发送：待发送列表

/// Deliver 一栏改成「待发送列表」：文字和文件混排，离线先落本地，设备上线自动发。
struct PoolOutboxPane: View {
    @EnvironmentObject private var state: PoolAppState
    @State private var draft = ""
    @State private var dropTargeted = false
    @State private var entryOpen = false
    @State private var composing = false

    private var target: PoolDevice? { state.currentPoolDevice }

    /// 只显示当前选中设备的待发送内容，切设备时列表跟着切。
    private var items: [PoolOutboxItem] {
        guard let target else { return state.outbox.items }
        return state.outbox.items.filter { $0.deviceID == target.id }
    }

    var body: some View {
        VStack(spacing: 0) {
            header

            Rectangle().fill(PoolTheme.hairline).frame(height: 1)

            ScrollView {
                LazyVStack(spacing: 8) {
                    if items.isEmpty {
                        emptyState
                    } else {
                        ForEach(items) { item in
                            PoolOutboxCard(item: item) {
                                state.outbox.retry(item.id)
                            } onDelete: {
                                state.outbox.remove(item.id)
                            }
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .padding(.bottom, 64)
            }
            .scrollIndicators(.hidden)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(dropTargeted ? PoolTheme.accent.opacity(0.08) : Color.clear)
            .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
                addFiles(providers)
            }
        }
        .background(PoolTheme.canvas)
        .overlay(alignment: .bottomTrailing) { sendEntry }
        .sheet(isPresented: $composing) { composeSheet }
    }

    // MARK: 右下角发送入口

    private var sendEntry: some View {
        VStack(alignment: .trailing, spacing: 10) {
            if entryOpen {
                VStack(spacing: 0) {
                    entryRow(title: "发送文字", icon: "text.alignleft") {
                        entryOpen = false
                        composing = true
                    }
                    entryRow(title: "发送本地文件", icon: "folder") {
                        entryOpen = false
                        pickFiles(photosOnly: false)
                    }
                    entryRow(title: "发送相册文件", icon: "photo.on.rectangle") {
                        entryOpen = false
                        pickFiles(photosOnly: true)
                    }
                }
                .frame(width: 186)
                .background(PoolTheme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(PoolTheme.hairline, lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }

            Button {
                withAnimation(.easeOut(duration: 0.16)) { entryOpen.toggle() }
            } label: {
                Image(systemName: entryOpen ? "xmark" : "plus")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 48, height: 48)
                    .background(
                        Circle().fill(PoolTheme.accent)
                    )
                    .shadow(color: PoolTheme.accent.opacity(0.45), radius: 10, y: 4)
            }
            .buttonStyle(.plain)
            .help("发送文字或文件")
        }
        .padding(.trailing, 20)
        .padding(.bottom, 18)
    }

    private func entryRow(title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(PoolTheme.accent)
                    .frame(width: 16)
                Text(title)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.primary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(height: 38)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: 发送文字

    private var composeSheet: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(target.map { PoolL("发送给 %@", $0.displayName) } ?? PoolL("发送文字"))
                .font(.system(size: 13, weight: .semibold))
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 10)

            ZStack(alignment: .topLeading) {
                TextEditor(text: $draft)
                    .font(.system(size: 13))
                    .scrollContentBackground(.hidden)
                    .padding(8)

                if draft.isEmpty {
                    Text("在这里粘贴或输入文本…")
                        .font(.system(size: 13))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 16)
                        .allowsHitTesting(false)
                }
            }
            .frame(minHeight: 150)
            .background(PoolTheme.surface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(PoolTheme.hairline, lineWidth: 1)
            )
            .padding(.horizontal, 16)

            HStack(spacing: 10) {
                Text("离开即清空，不留记录")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                Spacer(minLength: 8)
                Button("取消") {
                    composing = false
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("发送", action: sendComposed)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .frame(width: 460)
        .background(PoolTheme.canvas)
    }

    private func sendComposed() {
        guard let target else {
            state.toast = PoolL("先在左侧选一台设备")
            return
        }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        state.outbox.enqueue(text: text, device: target)
        draft = ""
        composing = false
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            Image(systemName: "tray")
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(.tertiary)
            Text(PoolL("待发送是空的"))
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.secondary)
            Text("点右下角 + 发送文字或文件；设备离线也先存在本地。")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }

    private func pickFiles(photosOnly: Bool) {
        guard let target else {
            state.toast = PoolL("先在左侧选一台设备")
            return
        }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        if photosOnly { panel.allowedContentTypes = [.image, .movie] }
        panel.prompt = PoolL("发送")
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            _ = state.outbox.enqueue(file: url, device: target)
        }
    }

    private func addFiles(_ providers: [NSItemProvider]) -> Bool {
        guard let target else { return false }
        var handled = false
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            handled = true
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                var url: URL?
                if let data = item as? Data {
                    url = URL(dataRepresentation: data, relativeTo: nil)
                } else if let raw = item as? URL {
                    url = raw
                }
                guard let url else { return }
                DispatchQueue.main.async {
                    _ = state.outbox.enqueue(file: url, device: target)
                }
            }
        }
        return handled
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(PoolL("待发送（%lld）", items.count))
                .font(.system(size: 12.5, weight: .semibold))
            Spacer(minLength: 8)
        }
        .padding(.horizontal, 14)
        .frame(height: 40)
    }
}

// MARK: - 接收：文字与文件混排

/// Accept 一栏改成收件箱：当前设备送来的文字和文件按时间混排。
struct PoolInboxPane: View {
    @EnvironmentObject private var state: PoolAppState
    @State private var filter: Filter = .all
    @State private var confirmClear = false
    @State private var selecting = false
    @State private var selection: Set<String> = []
    @State private var confirmDeleteSelection = false

    enum Filter: String, CaseIterable, Identifiable {
        case all, text, file
        var id: String { rawValue }
        var title: String {
            switch self {
            case .all: return "全部"
            case .text: return "文本"
            case .file: return "文件"
            }
        }
    }

    private var device: PoolDevice? { state.currentPoolDevice }

    private var texts: [PoolMessage] {
        guard let device else { return [] }
        return state.messages.messages
            .filter { !$0.isMine && $0.senderDeviceID == device.id && !$0.text.isEmpty }
    }

    private var files: [PoolFile] {
        state.boardTab == .accept && state.isIncomingScope ? state.filesInScope : []
    }

    private var entries: [PoolInboxEntry] {
        var list: [PoolInboxEntry] = []
        if filter != .file { list += texts.map(PoolInboxEntry.text) }
        if filter != .text { list += files.map(PoolInboxEntry.file) }
        return list.sorted { $0.date > $1.date }
    }

    private var allSelected: Bool {
        !entries.isEmpty && entries.allSatisfy { selection.contains($0.id) }
    }

    private func beginSelection() {
        selecting = true
        selection.removeAll()
    }

    private func cancelSelection() {
        selecting = false
        selection.removeAll()
    }

    private func toggle(_ id: String) {
        if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
    }

    private func toggleSelectAll() {
        if allSelected {
            selection.removeAll()
        } else {
            selection.formUnion(entries.map(\.id))
        }
    }

    private func deleteSelection() {
        let picked = selection
        for entry in entries where picked.contains(entry.id) {
            switch entry {
            case .text(let message): state.messages.delete(message)
            case .file(let file): try? state.library.remove(file, fromIncoming: true)
            }
        }
        cancelSelection()
    }

    var body: some View {
        VStack(spacing: 0) {
            header

            Rectangle().fill(PoolTheme.hairline).frame(height: 1)

            ScrollView {
                LazyVStack(spacing: 8) {
                    if entries.isEmpty {
                        emptyState
                    } else {
                        ForEach(entries) { entry in
                            HStack(spacing: 9) {
                                if selecting {
                                    PoolInboxSelectMark(isOn: selection.contains(entry.id))
                                }
                                card(for: entry)
                                    .allowsHitTesting(!selecting)
                            }
                            .contentShape(Rectangle())
                            .onTapGesture {
                                if selecting { toggle(entry.id) }
                            }
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            }
            .scrollIndicators(.hidden)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if selecting {
                Rectangle().fill(PoolTheme.hairline).frame(height: 1)
                selectionBar
            }
        }
        .background(PoolTheme.canvas)
        .onAppear {
            if let id = device?.id { state.messages.markRead(from: id) }
        }
        .alert("清空收件箱里的文本？", isPresented: $confirmClear) {
            Button("清空", role: .destructive) {
                for message in texts { state.messages.delete(message) }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("只删除文字记录；收到的文件还在 Accept 目录里，不受影响。")
        }
        .alert("删除选中的 \(selection.count) 项？", isPresented: $confirmDeleteSelection) {
            Button("删除", role: .destructive) { deleteSelection() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("文字记录会被删除；文件会从收件目录移除，无法恢复。")
        }
        .onChange(of: filter) { _ in
            if selecting { selection.removeAll() }
        }
        .onChange(of: entries.map(\.id)) { ids in
            if selecting { selection = selection.intersection(Set(ids)) }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(PoolL("收件箱"))
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer(minLength: 8)
                if !texts.isEmpty {
                    Button("清空文本") { confirmClear = true }
                        .buttonStyle(.plain)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 6) {
                ForEach(Filter.allCases) { item in
                    chip(item)
                }
                Spacer(minLength: 8)
                if selecting {
                    pill(allSelected ? "全不选" : "全选") { toggleSelectAll() }
                    pill("取消", emphasized: true) { cancelSelection() }
                } else if !entries.isEmpty {
                    pill("选择") { beginSelection() }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 9)
    }

    private var selectionBar: some View {
        HStack(spacing: 10) {
            Text(selection.isEmpty ? "未选择" : "已选 \(selection.count) 项")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(selection.isEmpty ? Color.secondary : Color.primary)
            Spacer(minLength: 8)
            Button("删除") { confirmDeleteSelection = true }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(selection.isEmpty ? Color.secondary : PoolTheme.danger)
                .disabled(selection.isEmpty)
        }
        .padding(.horizontal, 14)
        .frame(height: 38)
    }

    private func chip(_ item: Filter) -> some View {
        let selected = filter == item
        return Button {
            filter = item
        } label: {
            Text(item.title)
                .font(.system(size: 11, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? Color.primary : Color.secondary)
                .padding(.horizontal, 10)
                .frame(height: 22)
                .background(
                    Capsule().fill(selected ? PoolTheme.accent.opacity(0.16) : Color.white.opacity(0.05))
                )
                .overlay(
                    Capsule().stroke(selected ? PoolTheme.accent.opacity(0.45) : PoolTheme.hairline, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
    }

    private func pill(_ title: String, emphasized: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: emphasized ? .semibold : .regular))
                .foregroundStyle(emphasized ? Color.primary : Color.secondary)
                .padding(.horizontal, 11)
                .frame(height: 22)
                .background(Capsule().fill(Color.white.opacity(emphasized ? 0.09 : 0.05)))
                .overlay(
                    Capsule().stroke(emphasized ? Color.white.opacity(0.18) : PoolTheme.hairline, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            Image(systemName: "tray")
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(.tertiary)
            Text("这台设备还没送来内容")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.secondary)
            Text("它发来的文字和文件会按时间排在这里。")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }

    @ViewBuilder
    private func card(for entry: PoolInboxEntry) -> some View {
        switch entry {
        case .text(let message):
            PoolInboxTextCard(
                message: message,
                onDelete: { state.messages.delete(message) }
            )
        case .file(let file):
            PoolInboxFileCard(
                file: file,
                onOpen: { open(file) },
                onReveal: { state.reveal(file) },
                onDelete: {
                    try? state.library.remove(file, fromIncoming: true)
                }
            )
        }
    }

    private func open(_ file: PoolFile) {
        let url = state.library.paths.acceptURL(forRelativePath: file.relativePath)
        NSWorkspace.shared.open(url)
    }
}

/// 收件箱多选态左侧的勾选标。
private struct PoolInboxSelectMark: View {
    let isOn: Bool

    var body: some View {
        Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(isOn ? PoolTheme.accent : Color.white.opacity(0.26))
            .frame(width: 18)
    }
}

enum PoolInboxEntry: Identifiable {
    case text(PoolMessage)
    case file(PoolFile)

    var id: String {
        switch self {
        case .text(let message): return "text-" + message.id.uuidString
        case .file(let file): return "file-" + file.relativePath
        }
    }

    var date: Date {
        switch self {
        case .text(let message): return message.sentAt
        case .file(let file): return file.modifiedAt
        }
    }
}

// MARK: - 行内图标（对齐 iOS 收发列表）

private struct PoolGlyphBar: View {
    let width: CGFloat
    let unit: CGFloat

    var body: some View {
        Capsule()
            .fill(Color(nsColor: NSColor(srgbRed: 0.388, green: 0.878, blue: 0.549, alpha: 1)))
            .frame(width: width, height: unit * 0.07)
    }
}

private struct PoolTextGlyph: View {
    var size: CGFloat = 38

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
            .fill(Color(nsColor: NSColor(srgbRed: 0.067, green: 0.188, blue: 0.122, alpha: 1)))
            .frame(width: size, height: size)
            .overlay(
                VStack(alignment: .leading, spacing: size * 0.1) {
                    PoolGlyphBar(width: size * 0.46, unit: size)
                    PoolGlyphBar(width: size * 0.42, unit: size)
                    PoolGlyphBar(width: size * 0.30, unit: size)
                }
            )
    }
}

private struct PoolFileGlyph: View {
    let ext: String
    var size: CGFloat = 38

    private var symbol: String {
        switch ext.lowercased() {
        case "png", "jpg", "jpeg", "heic", "gif", "webp", "tiff", "bmp": return "photo"
        case "mp4", "mov", "m4v", "avi", "mkv": return "film"
        case "mp3", "wav", "m4a", "aac", "flac": return "waveform"
        case "pdf": return "doc.richtext"
        case "zip", "rar", "7z", "tar", "gz": return "archivebox"
        case "txt", "md", "rtf", "doc", "docx", "pages": return "doc.text"
        default: return "doc"
        }
    }

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
            .fill(PoolTheme.accent.opacity(0.16))
            .frame(width: size, height: size)
            .overlay(
                Image(systemName: symbol)
                    .font(.system(size: size * 0.42, weight: .regular))
                    .foregroundStyle(PoolTheme.accent)
            )
    }
}

private struct PoolCopyGlyphButton: View {
    let text: String
    @State private var copied = false

    var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            copied = true
            Task {
                try? await Task.sleep(nanoseconds: 1_400_000_000)
                copied = false
            }
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(copied ? PoolTheme.positive : Color.secondary)
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("复制")
    }
}

private struct PoolOutboxCard: View {
    let item: PoolOutboxItem
    var onRetry: () -> Void
    var onDelete: () -> Void

    private var stateHint: String {
        switch item.state {
        case .waiting: return "上线后自动发出"
        case .sending: return "发送中"
        case .sent: return "已送达"
        case .failed: return "发送失败，点此重试"
        }
    }

    var body: some View {
        HStack(alignment: .center, spacing: 11) {
            if item.kind == .text {
                PoolTextGlyph()
            } else {
                PoolFileGlyph(ext: (item.fileName as NSString).pathExtension.lowercased())
            }

            VStack(alignment: .leading, spacing: 3) {
                if item.kind == .text {
                    Text(item.text)
                        .font(.system(size: 13))
                        .foregroundStyle(.primary)
                        .lineLimit(4)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Button(action: item.state == .failed ? onRetry : {}) {
                        Text(stateHint)
                            .font(.system(size: 10.5))
                            .foregroundStyle(item.state == .failed ? PoolTheme.danger : Color.secondary)
                    }
                    .buttonStyle(.plain)
                    .disabled(item.state != .failed)
                } else {
                    Text(item.fileName)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(PoolFormat.bytes(item.byteCount))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                if item.state == .sending {
                    PoolProgressBar(progress: item.progress)
                        .padding(.top, 3)
                }
            }

            Spacer(minLength: 6)

            if item.kind == .text {
                PoolCopyGlyphButton(text: item.text)
            } else {
                Button(action: item.state == .failed ? onRetry : {}) {
                    Text(stateHint)
                        .font(.system(size: 10.5))
                        .foregroundStyle(item.state == .failed ? PoolTheme.danger : Color.secondary)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 84, alignment: .trailing)
                }
                .buttonStyle(.plain)
                .disabled(item.state != .failed)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(minHeight: 64)
        .background(PoolTheme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(PoolTheme.hairline, lineWidth: 1)
        )
        .contextMenu {
            if item.state == .failed {
                Button("重试", action: onRetry)
            }
            Button("从待发送列表移除", role: .destructive, action: onDelete)
        }
    }
}

private struct PoolProgressBar: View {
    let progress: Double

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(PoolTheme.hairline)
                Capsule()
                    .fill(PoolTheme.accent)
                    .frame(width: max(2, geo.size.width * min(max(progress, 0), 1)))
            }
        }
        .frame(height: 4)
    }
}

private struct PoolInboxTextCard: View {
    let message: PoolMessage
    var onDelete: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 11) {
            PoolTextGlyph()

            Text(message.text)
                .font(.system(size: 13))
                .foregroundStyle(.primary)
                .lineLimit(4)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)

            Spacer(minLength: 6)

            PoolCopyGlyphButton(text: message.text)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(minHeight: 64)
        .background(PoolTheme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(PoolTheme.hairline, lineWidth: 1)
        )
        .contextMenu {
            Button("删除", role: .destructive, action: onDelete)
        }
    }
}

private struct PoolInboxFileCard: View {
    let file: PoolFile
    var onOpen: () -> Void
    var onReveal: () -> Void
    var onDelete: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 11) {
            PoolFileGlyph(ext: (file.name as NSString).pathExtension.lowercased())

            VStack(alignment: .leading, spacing: 3) {
                Text(file.name)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(PoolFormat.bytes(file.byteCount))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Menu {
                Button("打开", action: onOpen)
                Button("在 Finder 中显示", action: onReveal)
                Divider()
                Button("删除", role: .destructive, action: onDelete)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 32)
            .help("更多操作")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(minHeight: 64)
        .background(PoolTheme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(PoolTheme.hairline, lineWidth: 1)
        )
    }
}
