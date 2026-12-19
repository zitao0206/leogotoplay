import AppKit
import PhotosUI
import QuickLook
import QuickLookThumbnailing
import UniformTypeIdentifiers
import LeogotoDropKit
import SwiftUI

/// 主窗口：可调宽的模块栏 + 内容。
struct DropRootView: View {
    @EnvironmentObject private var state: DropAppState
    /// 侧栏折叠态与会话一起留下，和 LeoCool 的侧栏开关一致。
    @AppStorage("drop.rail.collapsed") private var railCollapsed = false
    /// 栏宽也持久化：下次打开仍是用户拖出来的布局。
    @AppStorage("drop.devices.width") private var railWidth = 232.0

    var body: some View {
        VStack(spacing: 0) {
            if state.folderAccess.needsAuthorization {
                DropFolderGate()
            } else {
                HStack(spacing: 0) {
                    if !railCollapsed {
                        // LeoCool 的侧栏是一块浮起来的圆角面板，不贴窗口边。
                        DropRail(width: railWidth)
                            .padding(.leading, 6)
                            .padding(.trailing, 8)
                            .padding(.top, 6)
                            .padding(.bottom, 10)
                            .transition(.move(edge: .leading).combined(with: .opacity))
                        DropResizeHandle(width: $railWidth, range: 200...310)
                            .padding(.vertical, 14)
                    }
                    content
                        .background(DropTheme.canvas)
                }
                .background(DropTheme.windowBackdrop)
            }
        }
        .frame(minWidth: 860, minHeight: 560)
        // 系统统一布局窗口按钮与侧栏开关，折叠时不替换工具栏项。
        .toolbar {
            ToolbarItem(placement: .navigation) {
                if !state.folderAccess.needsAuthorization {
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) { railCollapsed.toggle() }
                    } label: {
                        Label(DropL(railCollapsed ? "展开侧栏" : "收起侧栏"), systemImage: "sidebar.left")
                    }
                    .labelStyle(.iconOnly)
                    .help(DropL(railCollapsed ? "展开侧栏" : "收起侧栏"))
                }
            }
        }
        .toolbarBackground(.hidden, for: .windowToolbar)
        .background(DropTheme.canvas.ignoresSafeArea(edges: .top))
        .navigationTitle(state.route.title)
        .task {
            await state.start()
            state.selectInitialDropDeviceIfNeeded()
        }
        .onChange(of: state.dropDevices.map(\.id)) { _ in state.selectInitialDropDeviceIfNeeded() }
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
            Text("\(DropLibrary.alias(for: request.deviceID) ?? request.deviceName) 想要与你建立连接")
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
        case .drop:
            DropWorkspacePane()
        case .devices:
            DropDevicesPane()
        case .settings:
            DropSettingsView(embedded: true)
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

struct DropWorkspacePane: View {
    @EnvironmentObject private var state: DropAppState

    var body: some View {
        Group {
            if state.selectedFolder == DropAppState.timedFolderKey {
                DropTimedList()
            } else if state.selectedFolder == DropAppState.unassignedIncomingKey {
                DropInboxPane()
            } else if let device = state.currentDropDevice {
                DropOutboxPane(device: device).id(device.id)
            } else {
                VStack(spacing: 16) {
                    Image(systemName: "laptopcomputer.and.iphone").font(.system(size: 44)).foregroundStyle(DropTheme.accent)
                    Text(DropL(state.library.prioritizedDevices.isEmpty ? "还没有配对的设备" : "设备列表")).font(.title2.bold())
                    Button(DropL(state.library.prioritizedDevices.isEmpty ? "添加设备" : "设备管理")) { state.open(.devices) }
                        .buttonStyle(.borderedProminent).controlSize(.large)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// 可拖动的栏间分隔：7pt 透明命中区，悬停时换成左右拉伸光标。
private struct DropResizeHandle: View {
    @Binding var width: Double
    let range: ClosedRange<Double>

    @State private var dragStartWidth: Double?
    @State private var hovering = false

    var body: some View {
        Color.clear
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
            .accessibilityLabel(DropL("拖动调整栏宽"))
            .help(DropL("拖动调整栏宽"))
    }
}

/// 最左的模块栏，结构对齐 LeoCool：顶部应用名，下面是带图标和文字的整行入口。
struct DropRail: View {
    @EnvironmentObject private var state: DropAppState
    var width: CGFloat = DropTheme.railWidth + 4

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("LeoDrop").font(.system(size: 21, weight: .bold))
                .padding(.horizontal, 14).padding(.vertical, 12)
            Button {
                state.open(.drop)
            } label: {
                Text(DropL("设备列表"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            DropTreePane()
                .contentShape(Rectangle())
                .onTapGesture {
                    if state.route != .drop { state.open(.drop) }
                }
            Divider().padding(10)
            railButton(.devices)
            railButton(.settings).padding(.bottom, 12)
        }
        .padding(.leading, 4)
        .frame(width: width)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(DropTheme.sidebarBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(DropTheme.sidebarBorder, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func railButton(_ route: DropRoute) -> some View {
        let selected = state.route == route
        return Button {
            state.open(route)
        } label: {
            HStack(spacing: 9) {
                Image(systemName: route.systemImage)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(selected ? Color.primary : DropTheme.accent)
                    .frame(width: 20)
                Text(route == .devices ? DropL("设备管理") : route.title)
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

/// 沙盒下拿不到 `~/LeoDrop/Share` 时的引导页。
struct DropFolderGate: View {
    @EnvironmentObject private var state: DropAppState

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "folder.badge.questionmark")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(DropTheme.accent)
            Text(DropL("接收目录"))
                .font(.system(size: 17, weight: .semibold))
            Text(state.folderAccess.lastError ?? DropL("需要一个可以被读写的位置来放池子。"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            Button(DropL("选择目录…")) {
                state.folderAccess.chooseFolder()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            Button(DropL("恢复默认位置")) { state.folderAccess.restoreDefault() }
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - 发送：待发送列表

/// 发送首页和两个箱页共用设备标题及投递目标。
struct DropOutboxPane: View {
    @EnvironmentObject private var state: DropAppState
    let device: DropDevice
    @State private var draft = ""
    @State private var dropTargeted = false
    @State private var composing = false
    @State private var previewURLs: [URL] = []
    @State private var previewOpen = false
    @State private var pastedPNG: Data?
    @State private var photoItems: [PhotosPickerItem] = []
    private var items: [DropOutboxItem] { state.outbox.items.filter { $0.deviceID == device.id } }
    private var mailbox: Bool { state.boardTab == .accept || state.showingQueue }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            if !mailbox {
                home
            } else if state.boardTab == .accept {
                DropInboxPane()
            } else {
                queue
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DropTheme.canvas)
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 16).fill(DropTheme.canvas.opacity(0.94))
                    .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(DropTheme.accent, lineWidth: 2))
                    .overlay(Text(DropL("发送给 %@", device.displayName)).font(.title2.bold()))
                    .padding(14).allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { state.queueDropped($0, to: device) }
        .sheet(isPresented: $composing, onDismiss: { draft = "" }) { composeSheet }
        .confirmationDialog(DropL("发送给 %@", device.displayName), isPresented: $previewOpen, titleVisibility: .visible) {
            Button(DropL("发送")) { sendPaste() }
            Button(DropL("取消"), role: .cancel) { pastedPNG = nil }
        } message: {
            Text(pastedPNG == nil ? previewURLs.map(\.lastPathComponent).joined(separator: "\n") : DropL("发送剪贴板中的图片？"))
        }
        .background {
            Group {
                Button(DropL("本机")) { state.selectShareDevice(device.id) }.keyboardShortcut("1")
                Button(DropReceiveText()) { state.selectBoardTab(.accept) }.keyboardShortcut("2")
                Button(DropL("发件箱")) { state.selectBoardTab(.deliver) }.keyboardShortcut("3")
            }.hidden()
        }
    }

    private var toolbar: some View {
        let receiving = state.boardTab == .accept
        let unread = state.unreadItems(for: device.id)
        return HStack(spacing: 14) {
            if state.showingQueue {
                Button { state.selectShareDevice(device.id) } label: {
                    Image(systemName: "chevron.left").frame(width: 26, height: 30)
                }.buttonStyle(.plain).help(DropL("传输"))
            }
            Text(DropL(receiving ? "接收" : "发送"))
                .font(.system(size: 24, weight: .bold))
                .accessibilityAddTraits(.isHeader)
            Spacer()
            HStack(spacing: 2) {
                modeButton("发送", selected: !receiving) {
                    if mailbox { state.selectShareDevice(device.id) }
                }
                modeButton("接收", selected: receiving, count: unread) {
                    if !receiving { state.selectBoardTab(.accept) }
                }
            }
            .padding(3)
            .background(DropTheme.surface, in: RoundedRectangle(cornerRadius: 10))
        }.padding(.horizontal, 26).frame(height: 66)
    }

    private func modeButton(_ title: String, selected: Bool, count: Int = 0,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(DropL(title))
                    .font(.system(size: 13, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? Color.primary : Color.secondary)
                if count > 0 { DropBadge(count: count, highlighted: true) }
            }
            .padding(.horizontal, 12)
            .frame(minWidth: 83, minHeight: 28)
            .background(selected ? Color.primary.opacity(0.13) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var home: some View {
        VStack(spacing: 18) {
            Button { state.selectBoardTab(.deliver) } label: {
                HStack(spacing: 10) {
                    Image(systemName: "paperplane").foregroundStyle(DropTheme.accent)
                    Text(DropL("待发送（%lld）", items.count)).font(.headline)
                    Spacer()
                    if let active = items.first(where: { $0.state == .sending }) {
                        ProgressView(value: active.progress).frame(width: 100)
                        Text(active.stateHint)
                    } else if items.contains(where: { $0.state == .failed }) {
                        Text(DropL("发送失败")).foregroundStyle(DropTheme.danger)
                    } else if let first = items.first { Text(first.stateHint).foregroundStyle(.secondary) }
                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                }.padding(.horizontal, 18).frame(height: 52)
                .background(DropTheme.surface, in: RoundedRectangle(cornerRadius: 12))
            }.buttonStyle(.plain)
            HStack(spacing: 14) {
                action("发送文字", "text.alignleft", .mint, "⌘N") { composing = true }.keyboardShortcut("n")
                action("发送文件", "folder", .orange, "⌘O") { pickFiles() }.keyboardShortcut("o")
            }
            Button { pickFiles() } label: {
                VStack(spacing: 12) {
                    Image(systemName: "square.and.arrow.down").font(.system(size: 34, weight: .medium))
                        .foregroundStyle(DropTheme.accent).frame(width: 78, height: 78)
                        .background(DropTheme.accent.opacity(0.11), in: Circle())
                    Text(DropL("将文件拖放到这里")).font(.system(size: 21, weight: .semibold))
                    Text(DropL(device.isOnline ? "或点击选择文件" : "设备离线，上线后自动发送"))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(DropTheme.surface.opacity(0.48), in: RoundedRectangle(cornerRadius: 20))
                .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(Color.secondary.opacity(0.38), style: StrokeStyle(lineWidth: 1.3, dash: [7, 6])))
                .contentShape(Rectangle())
            }.buttonStyle(.plain)
            HStack(spacing: 24) {
                PhotosPicker(selection: $photoItems, maxSelectionCount: 20, matching: .any(of: [.images, .videos])) {
                    Label(DropL("照片和视频"), systemImage: "photo")
                }
                .buttonStyle(.plain)
                Button { paste() } label: { Label(DropL("从剪贴板粘贴") + "  ⌘V", systemImage: "doc.on.clipboard") }
                    .keyboardShortcut("v").disabled(composing)
            }
            .foregroundStyle(.secondary).buttonStyle(.plain)
            .onChange(of: photoItems) { items in
                guard !items.isEmpty else { return }
                loadPhotos(items)
            }
        }.padding(26)
    }

    private func action(_ title: String, _ icon: String, _ color: Color, _ key: String,
                        perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.title2).foregroundStyle(color)
                    .frame(width: 44, height: 44).background(color.opacity(0.13), in: RoundedRectangle(cornerRadius: 12))
                Text(DropL(title)).font(.headline)
                Spacer()
                Text(key).foregroundStyle(.secondary)
            }.padding(.horizontal, 18).frame(maxWidth: .infinity, minHeight: 86)
                .background(DropTheme.surface, in: RoundedRectangle(cornerRadius: 16))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    @State private var filter: MailboxFilter = .all

    @State private var selectingQueue = false
    @State private var queueSelection: Set<String> = []
    @State private var confirmRemoval = false

    private func endQueueSelection() {
        queueSelection.removeAll()
        selectingQueue = false
        confirmRemoval = false
    }

    private var queue: some View {
        let visible = items.filter { item in
            switch filter {
            case .all: return true
            case .text: return item.kind == .text
            case .file: return item.kind == .file
            }
        }
        let eligible = Set(visible.filter { $0.state == .waiting || $0.state == .failed }.map(\.id))
        let selected = queueSelection.intersection(eligible)
        return VStack(spacing: 0) {
            HStack(spacing: 6) {
                MailboxFilters(filter: $filter)
                Spacer()
                if selectingQueue {
                    pill(selected == eligible ? "全不选" : "全选") {
                        queueSelection = selected == eligible ? [] : eligible
                    }
                    pill("取消", emphasized: true) { endQueueSelection() }
                } else {
                    pill("选择") { selectingQueue = true }
                        .disabled(eligible.isEmpty)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            Divider()
            ScrollView {
                LazyVStack(spacing: 8) {
                    if items.isEmpty {
                        emptyState
                    } else if visible.isEmpty {
                        Text(DropL("%@（0）", DropL(filter.title)))
                            .foregroundStyle(.secondary)
                            .padding(.top, 48)
                    }
                    ForEach(visible) { item in
                        HStack(spacing: 9) {
                            if selectingQueue {
                                DropInboxSelectMark(isOn: selected.contains(item.id))
                                    .opacity(eligible.contains(item.id) ? 1 : 0.3)
                            }
                            DropOutboxCard(item: item) {
                                state.outbox.retry(item.id)
                                Task { await state.outbox.flush(onlineDevices: [device]) }
                            } onDelete: {
                                state.outbox.remove(item.id)
                            }
                            .allowsHitTesting(!selectingQueue)
                        }
                        .contentShape(Rectangle())
                        .gesture(TapGesture().onEnded {
                            guard eligible.contains(item.id) else { return }
                            if !queueSelection.insert(item.id).inserted { queueSelection.remove(item.id) }
                        }, including: selectingQueue ? .gesture : .subviews)
                    }
                }.padding(16)
            }
            if selectingQueue {
                Divider()
                HStack {
                    Text(String(format: DropL("已选 %lld 项"), selected.count))
                    Spacer()
                    Button(DropL("从待发送列表移除")) { confirmRemoval = true }
                        .buttonStyle(.plain)
                        .foregroundStyle(selected.isEmpty ? Color.secondary : DropTheme.danger)
                        .disabled(selected.isEmpty)
                }
                .font(.system(size: 11.5, weight: .medium))
                .padding(.horizontal, 14)
                .frame(height: 38)
            }
        }
        .onChange(of: eligible) { ids in
            queueSelection.formIntersection(ids)
            if ids.isEmpty { endQueueSelection() }
        }
        .onChange(of: filter) { _ in queueSelection.removeAll() }
        .onDisappear { filter = .all; endQueueSelection() }
        .alert(String(format: DropL("删除选中的 %lld 项？"), selected.count), isPresented: $confirmRemoval) {
            Button(DropL("从待发送列表移除"), role: .destructive) {
                for item in items where selected.contains(item.id) && (item.state == .waiting || item.state == .failed) {
                    state.outbox.remove(item.id)
                }
                endQueueSelection()
            }
            Button(DropL("取消"), role: .cancel) {}
        }
    }

    private func paste() {
        let board = NSPasteboard.general
        pastedPNG = nil
        previewURLs = []
        if let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            previewURLs = urls
            previewOpen = true
        } else if let image = NSImage(pasteboard: board), let tiff = image.tiffRepresentation,
                  let data = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            pastedPNG = data
            previewOpen = true
        } else if let text = board.string(forType: .string), !text.isEmpty {
            draft = text
            composing = true
        } else { state.toast = DropL("剪贴板中没有可发送的内容") }
    }

    private func sendPaste() {
        guard let png = pastedPNG else {
            state.queueFiles(previewURLs, to: device)
            return
        }
        pastedPNG = nil
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Clipboard-\(UUID().uuidString).png")
        do {
            try png.write(to: url, options: .atomic)
            defer { try? FileManager.default.removeItem(at: url) }
            state.queueFiles([url], to: device)
        } catch { state.toast = error.localizedDescription }
    }

    // MARK: 发送文字

    private var composeSheet: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(DropL("发送给 %@", device.displayName))
                .font(.system(size: 13, weight: .semibold))
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 10)

            ZStack(alignment: .topLeading) {
                TextEditor(text: $draft)
                    .scrollContentBackground(.hidden)

                if draft.isEmpty {
                    Text("在这里粘贴或输入文本…")
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 5)
                        .allowsHitTesting(false)
                }
            }
            .font(.system(size: 13))
            .padding(8)
            .frame(minHeight: 150)
            .background(DropTheme.surface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(DropTheme.hairline, lineWidth: 1)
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
        .background(DropTheme.canvas)
    }

    private func sendComposed() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        state.outbox.enqueue(text: text, device: device)
        draft = ""
        composing = false
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            Image(systemName: "tray")
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(.tertiary)
            Text(DropL("待发送是空的"))
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.secondary)
            Text(DropL("返回传输页发送文字或文件"))
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }

    private func pickFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.prompt = DropL("发送")
        guard panel.runModal() == .OK else { return }
        state.queueFiles(panel.urls, to: device)
    }

    /// 相册条目是异步取数据的：先读成 Data，落到临时目录再当作文件入队。
    private func loadPhotos(_ items: [PhotosPickerItem]) {
        photoItems = []
        Task {
            let directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("LeoDropPick-\(UUID().uuidString)", isDirectory: true)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var urls: [URL] = []
            for (index, item) in items.enumerated() {
                guard let data = try? await item.loadTransferable(type: Data.self) else { continue }
                let ext = item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg"
                let stamp = Int(Date().timeIntervalSince1970)
                let url = directory.appendingPathComponent("相册-\(stamp)-\(index + 1).\(ext)")
                guard (try? data.write(to: url, options: .atomic)) != nil else { continue }
                urls.append(url)
            }
            guard !urls.isEmpty else { return }
            state.queueFiles(urls, to: device)
        }
    }
}

extension DropAppState {
    func queueFiles(_ urls: [URL], to device: DropDevice) {
        guard dropDevices.contains(where: { $0.id == device.id }) else { return }
        var added = 0
        for url in urls {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            guard url.isFileURL, (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            if outbox.enqueue(file: url, device: device) { added += 1 }
        }
        toast = added == urls.count ? DropL("发送给 %@", device.displayName) : DropL("部分文件无法添加，请检查文件权限")
    }

    func queueDropped(_ providers: [NSItemProvider], to device: DropDevice) -> Bool {
        let files = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        for provider in files {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { [weak self] item, _ in
                let url = (item as? URL) ?? (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
                Task { @MainActor in
                    if let url { self?.queueFiles([url], to: device) }
                    else { self?.toast = DropL("部分文件无法添加，请检查文件权限") }
                }
            }
        }
        return !files.isEmpty
    }
}

// MARK: - 接收：文字与文件混排

private enum MailboxFilter: String, CaseIterable, Identifiable {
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

private struct MailboxFilters: View {
    @Binding var filter: MailboxFilter

    var body: some View {
        HStack(spacing: 6) {
            ForEach(MailboxFilter.allCases) { item in
                chip(item)
            }
        }
    }

    private func chip(_ item: MailboxFilter) -> some View {
        let selected = filter == item
        return Button {
            filter = item
        } label: {
            Text(DropL(item.title))
                .font(.system(size: 11, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? Color.primary : Color.secondary)
                .padding(.horizontal, 10)
                .frame(height: 22)
                .background(
                    Capsule().fill(selected ? DropTheme.accent.opacity(0.16) : Color.white.opacity(0.05))
                )
                .overlay(
                    Capsule().stroke(selected ? DropTheme.accent.opacity(0.45) : DropTheme.hairline, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
    }
}

/// Accept 一栏改成收件箱：当前设备送来的文字和文件按时间混排。
struct DropInboxPane: View {
    @EnvironmentObject private var state: DropAppState
    @State private var expandedMessage: DropMessage?
    @State private var previewURL: URL?
    @State private var filter: MailboxFilter = .all
    @State private var selecting = false
    @State private var selection: Set<String> = []
    @State private var confirmDeleteSelection = false

    private var device: DropDevice? { state.currentDropDevice }

    private var texts: [DropMessage] {
        guard let device else { return [] }
        return state.messages.messages
            .filter { !$0.isMine && $0.senderDeviceID == device.id && !$0.text.isEmpty }
    }

    private var files: [DropFile] {
        state.boardTab == .accept && state.isIncomingScope ? state.filesInScope : []
    }

    private var entries: [DropInboxEntry] {
        var list: [DropInboxEntry] = []
        if filter != .file { list += texts.map(DropInboxEntry.text) }
        if filter != .text { list += files.map(DropInboxEntry.file) }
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

            Rectangle().fill(DropTheme.hairline).frame(height: 1)

            ScrollView {
                LazyVStack(spacing: 8) {
                    if entries.isEmpty {
                        emptyState
                    } else {
                        ForEach(entries) { entry in
                            HStack(spacing: 9) {
                                if selecting {
                                    DropInboxSelectMark(isOn: selection.contains(entry.id))
                                }
                                card(for: entry)
                                    .allowsHitTesting(!selecting)
                            }
                            .contentShape(Rectangle())
                            .gesture(TapGesture().onEnded { toggle(entry.id) },
                                     including: selecting ? .gesture : .subviews)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            }
            .scrollIndicators(.hidden)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if selecting {
                Rectangle().fill(DropTheme.hairline).frame(height: 1)
                selectionBar
            }
        }
        .background(DropTheme.canvas)
        .onAppear {
            if let id = device?.id { state.messages.markRead(from: id) }
        }
        .quickLookPreview($previewURL)
        .sheet(item: $expandedMessage) { message in
            VStack(spacing: 16) {
                HStack {
                    Text(DropL("文本")).font(.headline)
                    Spacer()
                    DropCopyGlyphButton(text: message.text)
                        .accessibilityLabel(DropL("复制"))
                    Button(DropL("关闭")) { expandedMessage = nil }
                        .keyboardShortcut(.cancelAction)
                }
                ScrollView {
                    Text(verbatim: message.text)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(20)
            .frame(width: 520, height: 380)
        }
        .alert(DropL("删除选中的 %lld 项？", count: selection.count), isPresented: $confirmDeleteSelection) {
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
        HStack(spacing: 6) {
            MailboxFilters(filter: $filter)
            Spacer(minLength: 8)
            if selecting {
                pill(allSelected ? "全不选" : "全选") { toggleSelectAll() }
                pill("取消", emphasized: true) { cancelSelection() }
            } else if !entries.isEmpty {
                pill("选择") { beginSelection() }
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
                .foregroundStyle(selection.isEmpty ? Color.secondary : DropTheme.danger)
                .disabled(selection.isEmpty)
        }
        .padding(.horizontal, 14)
        .frame(height: 38)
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
    private func card(for entry: DropInboxEntry) -> some View {
        switch entry {
        case .text(let message):
            DropInboxTextCard(
                message: message,
                onDelete: { state.messages.delete(message) }
            )
            .contentShape(Rectangle())
            .onTapGesture { expandedMessage = message }
            .overlay(alignment: .trailing) {
                DropCopyGlyphButton(text: message.text)
                    .padding(.trailing, 10)
            }
        case .file(let file):
            let url = state.library.paths.acceptURL(forRelativePath: file.relativePath)
            DropInboxFileCard(
                file: file,
                url: url,
                onOpen: { open(file) },
                onReveal: { state.reveal(file) },
                onDelete: {
                    try? state.library.remove(file, fromIncoming: true)
                }
            )
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { previewURL = url }
        }
    }

    private func open(_ file: DropFile) {
        let url = state.library.paths.acceptURL(forRelativePath: file.relativePath)
        NSWorkspace.shared.open(url)
    }
}

/// 收件箱多选态左侧的勾选标。
private struct DropInboxSelectMark: View {
    let isOn: Bool

    var body: some View {
        Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(isOn ? DropTheme.accent : Color.white.opacity(0.26))
            .frame(width: 18)
    }
}

enum DropInboxEntry: Identifiable {
    case text(DropMessage)
    case file(DropFile)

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

private struct DropGlyphBar: View {
    let width: CGFloat
    let unit: CGFloat

    var body: some View {
        Capsule()
            .fill(Color(nsColor: NSColor(srgbRed: 0.388, green: 0.878, blue: 0.549, alpha: 1)))
            .frame(width: width, height: unit * 0.07)
    }
}

private struct DropTextGlyph: View {
    var size: CGFloat = 38

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
            .fill(Color(nsColor: NSColor(srgbRed: 0.067, green: 0.188, blue: 0.122, alpha: 1)))
            .frame(width: size, height: size)
            .overlay(
                VStack(alignment: .leading, spacing: size * 0.1) {
                    DropGlyphBar(width: size * 0.46, unit: size)
                    DropGlyphBar(width: size * 0.42, unit: size)
                    DropGlyphBar(width: size * 0.30, unit: size)
                }
            )
    }
}

private struct DropFileGlyph: View {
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
            .fill(DropTheme.accent.opacity(0.16))
            .frame(width: size, height: size)
            .overlay(
                Image(systemName: symbol)
                    .font(.system(size: size * 0.42, weight: .regular))
                    .foregroundStyle(DropTheme.accent)
            )
    }
}

private struct DropCopyGlyphButton: View {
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
                .foregroundStyle(copied ? DropTheme.positive : Color.secondary)
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("复制")
    }
}

/// Leave normal clicks, scrolling and the inline retry button to SwiftUI.
private struct QueueSecondaryClick: NSViewRepresentable {
    let action: () -> Void

    final class Target: NSView {
        var action: (() -> Void)?
        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let event = NSApp.currentEvent,
                  event.type == .rightMouseDown ||
                  (event.type == .leftMouseDown && event.modifierFlags.contains(.control)) else { return nil }
            return super.hitTest(point)
        }
        override func rightMouseDown(with event: NSEvent) { action?() }
        override func mouseDown(with event: NSEvent) { action?() }
    }

    func makeNSView(context: Context) -> Target { Target() }
    func updateNSView(_ view: Target, context: Context) { view.action = action }
}

private struct DropOutboxCard: View {
    @State private var showActions = false
    let item: DropOutboxItem
    var onRetry: () -> Void
    var onDelete: () -> Void

    private var stateHint: String {
        switch item.state {
        case .waiting: return "上线后自动发出"
        case .sending: return "发送中"
        case .sent: return "已送达"
        case .failed: return DropL("传输失败")
        }
    }

    var body: some View {
        HStack(alignment: .center, spacing: 11) {
            if item.kind == .text {
                DropTextGlyph()
            } else {
                let url = URL(fileURLWithPath: item.storedPath)
                if !item.storedPath.isEmpty && DropThumbnailLoader.supports(url) {
                    DropFileThumbnail(url: url, fallbackIcon: UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true ? "photo" : "film",
                                      fallbackColor: DropTheme.accent, size: CGSize(width: 38, height: 38), cornerRadius: 9)
                } else {
                    DropFileGlyph(ext: (item.fileName as NSString).pathExtension.lowercased())
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                if item.kind == .text {
                    Text(item.text)
                        .font(.system(size: 13))
                        .foregroundStyle(.primary)
                        .lineLimit(4)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    if item.state != .failed {
                        Text(stateHint).font(.system(size: 10.5)).foregroundStyle(.secondary)
                    }
                } else {
                    Text(item.fileName)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(DropFormat.bytes(item.byteCount))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                if item.state == .sending {
                    DropProgressBar(progress: item.progress)
                        .padding(.top, 3)
                }
            }

            Spacer(minLength: 6)

            if item.state == .failed {
                Button(action: onRetry) {
                    HStack(spacing: 6) {
                        Text(stateHint).font(.system(size: 11))
                        Image(systemName: "arrow.clockwise").font(.system(size: 13, weight: .medium))
                    }
                    .fixedSize()
                    .foregroundStyle(DropTheme.danger)
                    .frame(minHeight: 32)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(DropL("重试"))
                .accessibilityLabel(stateHint + ", " + DropL("重试"))
            } else if item.kind != .text {
                Text(stateHint).font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
            if item.kind == .text {
                DropCopyGlyphButton(text: item.text)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(minHeight: 64)
        .background(DropTheme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(DropTheme.hairline, lineWidth: 1)
        )
        .overlay {
            QueueSecondaryClick { showActions = true }
        }
        .onLongPressGesture { showActions = true }
        .sheet(isPresented: $showActions) {
            VStack(spacing: 18) {
                Text(item.kind == .text ? item.text : item.fileName)
                    .font(.headline).lineLimit(1).truncationMode(.middle)
                HStack(spacing: 12) {
                    Button(DropL("取消")) { showActions = false }
                        .keyboardShortcut(.cancelAction)
                    Button(DropL("删除"), role: .destructive) {
                        showActions = false
                        onDelete()
                    }
                    Button(DropL("重试")) {
                        showActions = false
                        onRetry()
                    }
                    .disabled(item.state == .sent)
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding(24)
            .frame(minWidth: 320, maxWidth: 440)
            .background(DropTheme.surface)
        }
    }
}

private struct DropProgressBar: View {
    let progress: Double

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(DropTheme.hairline)
                Capsule()
                    .fill(DropTheme.accent)
                    .frame(width: max(2, geo.size.width * min(max(progress, 0), 1)))
            }
        }
        .frame(height: 4)
    }
}

private struct DropInboxTextCard: View {
    let message: DropMessage
    var onDelete: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 11) {
            DropTextGlyph()

            Text(message.text)
                .font(.system(size: 13))
                .foregroundStyle(.primary)
                .lineLimit(4)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)

            Spacer(minLength: 6)

            Color.clear.frame(width: 32, height: 32)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(minHeight: 64)
        .background(DropTheme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(DropTheme.hairline, lineWidth: 1)
        )
        .contextMenu {
            Button("删除", role: .destructive, action: onDelete)
        }
    }
}

private struct DropInboxFileCard: View {
    let file: DropFile
    let url: URL
    @Environment(\.displayScale) private var scale
    @State private var thumbnail: NSImage?

    private var fileIcon: String {
        UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true ? "photo" : "film"
    }

    private var isMedia: Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .image) || type.conforms(to: .movie) || type.conforms(to: .video)
    }

    var onOpen: () -> Void
    var onReveal: () -> Void
    var onDelete: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 11) {
            if DropThumbnailLoader.supports(url) {
                DropFileThumbnail(url: url, fallbackIcon: fileIcon, fallbackColor: DropTheme.accent,
                                  size: CGSize(width: 38, height: 38), cornerRadius: 9)
                    .id(ThumbnailKey(url: url, modified: file.modifiedAt, scale: scale))
            } else if let thumbnail {
                Image(nsImage: thumbnail).resizable().scaledToFill()
                    .frame(width: 38, height: 38)
                    .clipShape(RoundedRectangle(cornerRadius: 9))
            } else if isMedia {
                DropFileGlyph(ext: url.pathExtension)
            } else {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                    .resizable().scaledToFit()
                    .frame(width: 38, height: 38)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(file.name)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(DropFormat.bytes(file.byteCount))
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
        .task(id: ThumbnailKey(url: url, modified: file.modifiedAt, scale: scale)) {
            thumbnail = nil
            guard isMedia, !DropThumbnailLoader.supports(url) else { return }
            let request = QLThumbnailGenerator.Request(
                fileAt: url, size: CGSize(width: 88, height: 88),
                scale: scale, representationTypes: .thumbnail
            )
            let result = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request)
            guard !Task.isCancelled else { return }
            thumbnail = result?.nsImage
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(minHeight: 64)
        .background(DropTheme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(DropTheme.hairline, lineWidth: 1)
        )
    }
}

private struct ThumbnailKey: Hashable {
    let url: URL
    let modified: Date
    let scale: CGFloat
}

private func pill(_ title: String, emphasized: Bool = false, action: @escaping () -> Void) -> some View {
    Button(action: action) {
        Text(DropL(title))
            .font(.system(size: 11, weight: emphasized ? .semibold : .regular))
            .foregroundStyle(emphasized ? Color.primary : Color.secondary)
            .padding(.horizontal, 11)
            .frame(height: 22)
            .background(Capsule().fill(Color.white.opacity(emphasized ? 0.09 : 0.05)))
            .overlay(
                Capsule().stroke(emphasized ? Color.white.opacity(0.18) : DropTheme.hairline, lineWidth: 1)
            )
    }
    .buttonStyle(.plain)
}
