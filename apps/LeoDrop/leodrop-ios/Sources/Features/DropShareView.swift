import SwiftUI
import PhotosUI
import Photos
import UIKit
import UniformTypeIdentifiers
import LeogotoDropKit

private enum DropSegment: String, CaseIterable {
    case share
    case accept

    var title: String {
        switch self {
        case .share: return DropLocalization.text("发送")
        case .accept: return DropLocalization.receiveText()
        }
    }

    static var launchDefault: DropSegment {
        let args = ProcessInfo.processInfo.arguments
        if let index = args.firstIndex(of: "-startDropSegment"), index + 1 < args.count,
           let parsed = DropSegment(rawValue: args[index + 1]) {
            return parsed
        }
        return .share
    }
}

/// 发送 / 接收两个列表共用的筛选：全部、文本、文件。
private enum DropListFilter: String, CaseIterable, Identifiable {
    case all
    case text
    case file

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return DropL("全部")
        case .text: return DropL("文本")
        case .file: return DropL("文件")
        }
    }

    func matches(text: Bool) -> Bool {
        switch self {
        case .all: return true
        case .text: return text
        case .file: return !text
        }
    }
}

private struct DeviceSwitcherFrameKey: PreferenceKey {
    static var defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        value = nextValue()
    }
}

/// 单设备工作台：设备头部、Share / Accept、当前设备的文件列表。
struct DropShareView: View {
    @EnvironmentObject private var model: DropAppModel

    @State private var showDeviceMenu = false
    @State private var deviceSwitcherFrame: CGRect = .zero
    @State private var showOutbox = false
    @State private var showInbox = false
    @State private var showCompose = false
    @State private var composeText = ""
    @State private var showPairing = false
    @State private var showSettings = false
    @State private var showDevices = false
    @State private var showPhotoPicker = false
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showFileImporter = false
    @State private var acceptSheet: AcceptSheet?
    @State private var exportEntry: DropEntry?
    @State private var didRouteLaunchArgument = false

    private enum AcceptSheet: Identifiable {
        case actions(DropEntry)
        case rename(DropEntry)
        case delete(DropEntry)

        var id: String {
            switch self {
            case .actions(let entry): return "actions-\(entry.id)"
            case .rename(let entry): return "rename-\(entry.id)"
            case .delete(let entry): return "delete-\(entry.id)"
            }
        }

        var entry: DropEntry {
            switch self {
            case .actions(let entry), .rename(let entry), .delete(let entry): return entry
            }
        }
    }

    private var peer: DropPeer? { model.currentPeer }

    private var shareEntries: [DropEntry] {
        guard let peer else { return [] }
        return model.deliveredEntries(for: peer)
    }

    private var acceptGroup: DropAcceptGroup? {
        guard let peer else { return nil }
        return model.acceptGroups.first {
            model.peer(forAcceptFolder: $0.folderName)?.id == peer.id
        }
    }

    private var receiveCount: Int {
        guard let peer else { return 0 }
        return (acceptGroup?.entries.count ?? 0) + model.receivedNotes(for: peer).count
    }

    @State private var shareFilter: DropListFilter = .all
    @State private var inboxFilter: DropListFilter = .all

    @State private var segment: DropSegment = .launchDefault

    // 多选与二次确认删除
    @State private var shareSelecting = false
    @State private var inboxSelecting = false
    @State private var shareSelection: Set<String> = []
    @State private var inboxSelection: Set<String> = []
    @State private var deleteRequest: DropDeleteRequest?

    var body: some View {
        ZStack(alignment: .top) {
            Color.dropBg.ignoresSafeArea()

            VStack(spacing: 0) {
                // 标题靠左，在线设备入口放在顶栏正中间，设置收在右上角。
                ZStack {
                    HStack {
                        Text(DropL("传输"))
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(Color.dropInk)
                        Spacer(minLength: 0)

                        if peer != nil {
                            Button {
                                segment = .accept
                                showInbox = true
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "tray.and.arrow.down")
                                        .font(.system(size: 12, weight: .semibold))
                                    Text(DropL("收件箱"))
                                        .font(.system(size: 12.5, weight: .medium))
                                    Text("\(receiveCount)")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(Color.dropInk3)
                                }
                                .foregroundStyle(Color.dropInk2)
                                .padding(.horizontal, 11)
                                .frame(height: 30)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(Color(dropHex: 0x1B1C22))
                                )
                                .overlay(
                                    Capsule(style: .continuous)
                                        .stroke(Color.white.opacity(0.08), lineWidth: 0.5)
                                )
                                .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .opacity(selectionMode ? 0.45 : 1)
                            .disabled(selectionMode)
                            .accessibilityLabel("Receive")
                        }
                    }

                    if peer != nil {
                        Button {
                            toggleDeviceMenu()
                        } label: {
                            switcher
                                .background(
                                    GeometryReader { proxy in
                                        Color.clear.preference(
                                            key: DeviceSwitcherFrameKey.self,
                                            value: proxy.frame(in: .named("dropRoot"))
                                        )
                                    }
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(height: 46)
                .padding(.horizontal, 16)

                if let peer {
                    workspace(for: peer)
                } else {
                    DropEmptyState(
                        icon: "tray",
                        title: "池子还没有设备",
                        detail: "先配对一台 Mac、iPhone 或 iPad，文件只会投递给已配对的设备。",
                        actionTitle: "配对新设备",
                        action: { showPairing = true }
                    )
                    .padding(.horizontal, 20)
                    .padding(.top, 24)
                    Spacer(minLength: 0)
                }
            }

            if showDeviceMenu, let peer {
                Color.black.opacity(0.58)
                    .ignoresSafeArea()
                    .onTapGesture { closeDeviceMenu() }
                    .transition(.opacity)
                    .zIndex(20)

                VStack(spacing: 0) {
                    deviceMenu(current: peer)
                        .padding(.horizontal, 20)
                    Spacer(minLength: 0)
                }
                .padding(.top, max(deviceSwitcherFrame.maxY + 6, 58))
                .transition(.opacity.combined(with: .move(edge: .top)))
                .zIndex(21)
            }

        }
        .overlay {
            deleteConfirmOverlay
        }
        .coordinateSpace(name: "dropRoot")
        .onPreferenceChange(DeviceSwitcherFrameKey.self) { deviceSwitcherFrame = $0 }
        .animation(.easeOut(duration: 0.16), value: showDeviceMenu)
        .animation(.easeOut(duration: 0.16), value: segment)
        .sheet(isPresented: $showOutbox, onDismiss: { cancelSelection() }) {
            if let peer {
                outboxSheet(peer)
                    .presentationDetents([.fraction(0.82)])
                    .presentationDragIndicator(.visible)
                    .presentationCornerRadius(26)
                    .presentationBackground(Color(dropHex: 0x0E0E12))
            }
        }
        .sheet(isPresented: $showInbox, onDismiss: {
            segment = .share
            cancelSelection()
        }) {
            if let peer {
                inboxSheet(peer)
                    .presentationDetents([.fraction(0.86)])
                    .presentationDragIndicator(.visible)
                    .presentationCornerRadius(26)
                    .presentationBackground(Color(dropHex: 0x0E0E12))
            }
        }
        .sheet(isPresented: $showCompose) {
            composeSheet
                .presentationDetents([.fraction(0.62)])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(26)
                .presentationBackground(Color(dropHex: 0x0E0E12))
        }
        .sheet(isPresented: $showPairing) {
            DropPairingFlowSheet()
                .environmentObject(model)
                .presentationDetents([.fraction(0.47)])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(22)
                .presentationBackground(Color.dropSheet)
        }
        .sheet(isPresented: $showSettings) {
            DropSettingsView()
                .environmentObject(model)
                .presentationDetents([.fraction(0.94)])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(22)
                .presentationBackground(Color.dropBg)
        }
        .sheet(isPresented: $showDevices) {
            DropDevicesView()
                .environmentObject(model)
                .presentationDetents([.fraction(0.94)])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(22)
                .presentationBackground(Color.dropBg)
        }
        .sheet(item: $acceptSheet) { sheet in
            acceptSheetView(sheet)
                .presentationDetents([.fraction(0.5)])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(22)
                .presentationBackground(Color.dropSheet)
        }
        .sheet(item: $exportEntry) { entry in
            DropExportSheet(url: model.fileURL(for: entry))
        }
        .photosPicker(
            isPresented: $showPhotoPicker,
            selection: $photoItems,
            maxSelectionCount: 20,
            matching: .any(of: [.images, .videos])
        )
        .onChange(of: photoItems) { _, items in
            guard !items.isEmpty else { return }
            Task {
                for item in items { await importPhoto(item) }
                photoItems = []
            }
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.item],
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result, let peer {
                for url in urls { _ = model.enqueueFile(at: url, to: peer) }
            }
        }
        .onChange(of: model.selectedPeerID) { _, _ in
            if acceptSheet != nil { acceptSheet = nil }
        }
        .task { routeLaunchArgumentIfNeeded() }
    }

    // MARK: - 工作台

    private func workspace(for peer: DropPeer) -> some View {
        VStack(spacing: 0) {
            deviceBar(peer)
            shareHome(peer)
        }
        // 单页结构：设备头、分段栏和内容直接铺满全屏，不再套圆角卡片。
        .background(Color.dropCard)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// 首页就是三种发送方式 + 待发送入口：三张卡高度收一半后整体垂直居中，
    /// 待发送仍是贴底的一行入口。
    private func shareHome(_ peer: DropPeer) -> some View {
        VStack(spacing: 12) {
            addSourceRow(
                icon: "text.alignleft",
                tint: Color(dropHex: 0x7FD6B0),
                background: Color(dropHex: 0x34C759).opacity(0.16),
                title: "发送文字",
                subtitle: "粘贴或输入一段文字"
            ) {
                showCompose = true
            }

            addSourceRow(
                icon: "folder",
                tint: Color(dropHex: 0xE8AE55),
                background: Color(dropHex: 0xF5A623).opacity(0.13),
                title: "发送本地文件",
                subtitle: "从「文件」里选任意文件"
            ) {
                showFileImporter = true
            }

            addSourceRow(
                icon: "photo.on.rectangle",
                tint: Color(dropHex: 0xB49BFF),
                background: Color(dropHex: 0x8B5CF6).opacity(0.16),
                title: "发送相册文件",
                subtitle: "照片和视频"
            ) {
                showPhotoPicker = true
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 14)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottom) {
            outboxEntry(peer)
                .padding(.horizontal, 18)
                .padding(.bottom, 16)
        }
    }

    /// 待发送不再占首页版面，收成一行入口，点开才是列表。
    private func outboxEntry(_ peer: DropPeer) -> some View {
        let count = model.outboxList(for: peer).count
        return Button {
            segment = .share
            showOutbox = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "paperplane")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.dropAccent)
                    .frame(width: 30, height: 30)
                    .background(Color.dropAccent.opacity(0.14))
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

                Text(DropL("待发送"))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.dropInk)

                Text("\(count)")
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Color.dropInk3)

                Spacer(minLength: 0)

                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color(dropHex: 0x5C5C65))
            }
            .padding(.horizontal, 14)
            .frame(height: 58)
            .background(Color(dropHex: 0x1B1C22))
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.white.opacity(0.07), lineWidth: 0.5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func outboxSheet(_ peer: DropPeer) -> some View {
        VStack(spacing: 0) {
            workspaceHeader(for: peer)
            fileWorkspace
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(dropHex: 0x0E0E12))
    }

    /// 收件箱同样收进蒙层：顶栏那颗胶囊只是入口，不再把首页切成两半。
    private func inboxSheet(_ peer: DropPeer) -> some View {
        VStack(spacing: 0) {
            listHeader(
                title: DropL("收件箱"),
                count: receiveCount,
                selected: inboxFilter
            ) { item in
                inboxFilter = item
            }
            fileWorkspace
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(dropHex: 0x0E0E12))
    }

    private func toggleDeviceMenu() {
        guard !model.devices.isEmpty else {
            showPairing = true
            return
        }
        showDeviceMenu.toggle()
    }

    private func deviceBar(_ peer: DropPeer) -> some View {
        HStack(spacing: 10) {
            DropDeviceGlyph(name: peer.name, size: 38)

            VStack(alignment: .leading, spacing: 3) {
                Text(model.shortName(peer.name))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.dropInk)
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: 5) {
                    DropStatusDot(online: peer.isOnline)
                    Text(statusLine(peer))
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.dropInk3)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.white.opacity(0.07))
                .frame(height: 0.5)
        }
    }

    private var switcher: some View {
        HStack(spacing: 6) {
            Text(switcherText)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.dropInk2)
                .lineLimit(1)
            Image(systemName: "chevron.down")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Color.dropLabel)
                .rotationEffect(.degrees(showDeviceMenu ? 180 : 0))
        }
        .padding(.horizontal, 10)
        .frame(height: 32)
        .background(Color.white.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.white.opacity(0.075), lineWidth: 0.5)
        )
    }

    private var switcherText: String {
        let count = model.onlinePeers.count
        let format = count > 1 ? "切换 · %lld 台在线" : "%lld 台在线"
        return String(format: DropL(format), count)
    }

    private func statusLine(_ peer: DropPeer) -> String {
        peer.isOnline ? DropL("在线") : DropL("离线")
    }

    /// 列表标题靠左 + 一行筛选标签。
    private func workspaceHeader(for peer: DropPeer) -> some View {
        let isShare = segment == .share
        return listHeader(
            title: isShare ? DropL("待发送") : DropL("收件箱"),
            count: isShare ? model.outboxList(for: peer).count : receiveCount,
            selected: isShare ? shareFilter : inboxFilter
        ) { item in
            if isShare {
                shareFilter = item
            } else {
                inboxFilter = item
            }
        }
    }

    /// 标题靠左 + 一行筛选标签，发送页与收件箱蒙层共用。
    private func listHeader(
        title: String?,
        count: Int,
        selected: DropListFilter,
        onSelect: @escaping (DropListFilter) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                if let title {
                    Text(title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.dropInk)
                    Text("\(count)")
                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                        .foregroundStyle(Color.dropInk3)
                }

                Spacer(minLength: 0)
            }

            HStack(spacing: 8) {
                ForEach(DropListFilter.allCases) { item in
                    filterChip(item, selected: selected == item) {
                        withAnimation(.easeOut(duration: 0.14)) { onSelect(item) }
                    }
                }
                Spacer(minLength: 0)

                // 列表为空时没有可选择的内容，不显示「选择」。
                if !visibleRowIDs.isEmpty || selectionMode {
                    Button {
                        if selectionMode {
                            cancelSelection()
                        } else {
                            beginSelection()
                        }
                    } label: {
                        Text(selectionMode ? DropL("取消") : DropL("选择"))
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(selectionMode ? Color.dropInk : Color.dropInk2)
                            .padding(.horizontal, 12)
                            .frame(height: 30)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(selectionMode ? Color.white.opacity(0.12) : Color.clear)
                            )
                            .overlay(
                                Capsule(style: .continuous)
                                    .stroke(Color.white.opacity(0.1), lineWidth: 0.6)
                            )
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)

                    if selectionMode {
                        Button {
                            toggleSelectAll()
                        } label: {
                            Text(allSelected ? DropL("全不选") : DropL("全选"))
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(Color.dropInk2)
                                .padding(.horizontal, 12)
                                .frame(height: 30)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(Color.white.opacity(0.06))
                                )
                                .overlay(
                                    Capsule(style: .continuous)
                                        .stroke(Color.white.opacity(0.1), lineWidth: 0.6)
                                )
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .transition(.identity)
                    }
                }
            }
            .animation(nil, value: selectionMode)
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.white.opacity(0.07))
                .frame(height: 0.5)
        }
    }

    private func filterChip(
        _ item: DropListFilter,
        selected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(item.title)
                .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? Color.dropInk : Color.dropInk3)
                .padding(.horizontal, 14)
                .frame(height: 30)
                .background(
                    Capsule(style: .continuous)
                        .fill(selected ? Color.white.opacity(0.12) : Color.clear)
                )
                .overlay(
                    Capsule(style: .continuous)
                        .stroke(Color.white.opacity(0.1), lineWidth: 0.6)
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var fileWorkspace: some View {
        VStack(spacing: 0) {
            if let error = model.rootsError {
                Text(error)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.dropRed)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.top, 6)
            }

            if segment == .share {
                shareList
            } else {
                acceptList
            }

            if selectionMode {
                selectionBar(count: selectionCount) {
                    deleteSelection()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color.dropSelected)
    }

    /// 列表统一用 List：左滑删除走系统 swipeActions，才不会被行内拖拽手势吃掉纵向滚动。
    private func dropList<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        List {
            content()
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 0)
        .contentMargins(.top, 2, for: .scrollContent)
        .contentMargins(.leading, 12, for: .scrollContent)
        .contentMargins(.trailing, 12, for: .scrollContent)
        .contentMargins(.bottom, 15, for: .scrollContent)
        .scrollIndicators(.hidden)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func listEmptyState(_ view: DropEmptyState) -> some View {
        ScrollView {
            view.padding(.top, 24)
        }
        .scrollIndicators(.hidden)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var shareList: some View {
        let all = model.outboxList(for: peer)
        let list = all.filter { shareFilter.matches(text: $0.isText) }
        if list.isEmpty {
            if all.isEmpty {
                listEmptyState(
                    DropEmptyState(
                        icon: "paperplane",
                        title: DropL("待发送是空的"),
                        detail: "点右下角 +，发送文字或本地文件、相册文件；设备离线也先存在本机，上线后自动发出。"
                    )
                )
            } else {
                listEmptyState(
                    DropEmptyState(
                        icon: "line.3.horizontal.decrease",
                        title: "没有符合筛选的内容",
                        detail: "换一个筛选标签看看。"
                    )
                )
            }
        } else {
            dropList {
                ForEach(list) { item in
                    shareRow(item)
                }
            }
        }
    }

    private func shareRow(_ item: DropOutboxItem) -> some View {
        let selected = shareSelection.contains(item.id)
        return HStack(spacing: 10) {
            if shareSelecting {
                DropSelectDot(selected: selected)
            }
            DropOutboxRow(
                item: item,
                showsDivider: true,
                onRetry: { model.retryOutbox(item.id) },
                onDelete: {
                    requestDelete(count: 1) { model.removeOutbox(item.id) }
                }
            )
        }
        .contentShape(Rectangle())
        .onTapGesture {
            guard shareSelecting else { return }
            toggle(&shareSelection, id: item.id)
        }
        .listRowInsets(EdgeInsets())
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if !shareSelecting {
                Button(role: .destructive) {
                    requestDelete(count: 1) { model.removeOutbox(item.id) }
                } label: {
                    Label(DropL("删除"), systemImage: "trash")
                }
            }
        }
    }

    @ViewBuilder
    private var acceptList: some View {
        let entries = acceptGroup?.entries ?? []
        let notes = peer.map { model.receivedNotes(for: $0) } ?? []
        let allRows = mixedInbox(entries: entries, notes: notes)
        let rows = allRows.filter { inboxFilter.matches(text: $0.isNote) }

        if rows.isEmpty {
            if allRows.isEmpty {
                listEmptyState(
                    DropEmptyState(
                        icon: "tray.and.arrow.down",
                        title: "还没有收到内容",
                        detail: "这台设备发来的文字和文件会按时间混排在这里。"
                    )
                )
            } else {
                listEmptyState(
                    DropEmptyState(
                        icon: "line.3.horizontal.decrease",
                        title: "没有符合筛选的内容",
                        detail: "换一个筛选标签看看。"
                    )
                )
            }
        } else {
            dropList {
                ForEach(rows) { row in
                    inboxRow(row)
                }
            }
        }
    }

    private func inboxRow(_ row: DropInboxRow) -> some View {
        let selected = inboxSelection.contains(row.id)
        return HStack(spacing: 10) {
            if inboxSelecting {
                DropSelectDot(selected: selected)
            }
            switch row {
            case .file(let entry):
                DropWorkspaceFileRow(
                    entry: entry,
                    showsDivider: true,
                    onActions: { openAcceptActions(entry) }
                )
                .onLongPressGesture(minimumDuration: 0.48) {
                    guard !inboxSelecting else { return }
                    openAcceptActions(entry)
                }
            case .note(let note):
                DropInboxNoteRow(
                    note: note,
                    showsDivider: true,
                    showsActions: !inboxSelecting
                )
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            guard inboxSelecting else { return }
            toggle(&inboxSelection, id: row.id)
        }
        .listRowInsets(EdgeInsets())
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if !inboxSelecting {
                Button(role: .destructive) {
                    requestDelete(count: 1) { removeInboxRow(row) }
                } label: {
                    Label(DropL("删除"), systemImage: "trash")
                }
            }
        }
    }

    // MARK: - 选择与删除

    private var selectionMode: Bool {
        segment == .share ? shareSelecting : inboxSelecting
    }

    private var selectionCount: Int {
        segment == .share ? shareSelection.count : inboxSelection.count
    }

    private func beginSelection() {
        if segment == .share {
            shareSelecting = true
        } else {
            inboxSelecting = true
        }
    }

    private func cancelSelection() {
        shareSelection.removeAll()
        shareSelecting = false
        inboxSelection.removeAll()
        inboxSelecting = false
    }

    private func deleteSelection() {
        if segment == .share {
            deleteSelectedOutbox()
        } else {
            deleteSelectedInbox()
        }
    }

    /// 当前筛选下可见的行 id，供全选使用。
    private var visibleRowIDs: [String] {
        switch segment {
        case .share:
            return model.outboxList(for: peer)
                .filter { shareFilter.matches(text: $0.isText) }
                .map(\.id)
        case .accept:
            let entries = acceptGroup?.entries ?? []
            let notes = peer.map { model.receivedNotes(for: $0) } ?? []
            return mixedInbox(entries: entries, notes: notes)
                .filter { inboxFilter.matches(text: $0.isNote) }
                .map(\.id)
        }
    }

    private var allSelected: Bool {
        let ids = visibleRowIDs
        guard !ids.isEmpty else { return false }
        let current = segment == .share ? shareSelection : inboxSelection
        return ids.allSatisfy { current.contains($0) }
    }

    private func toggleSelectAll() {
        let ids = visibleRowIDs
        if allSelected {
            if segment == .share { shareSelection.removeAll() } else { inboxSelection.removeAll() }
        } else if segment == .share {
            shareSelection = Set(ids)
        } else {
            inboxSelection = Set(ids)
        }
    }

    private func toggle(_ set: inout Set<String>, id: String) {
        if set.contains(id) {
            set.remove(id)
        } else {
            set.insert(id)
        }
    }

    private func requestDelete(count: Int, action: @escaping () -> Void) {
        deleteRequest = DropDeleteRequest(count: count, action: action)
    }

    private func removeInboxRow(_ row: DropInboxRow) {
        switch row {
        case .file(let entry): model.removeAcceptEntry(entry)
        case .note(let note): model.removeNote(id: note.id)
        }
    }

    private func deleteSelectedOutbox() {
        let ids = shareSelection
        guard !ids.isEmpty else { return }
        requestDelete(count: ids.count) {
            ids.forEach { model.removeOutbox($0) }
            shareSelection.removeAll()
            shareSelecting = false
        }
    }

    private func deleteSelectedInbox() {
        guard let peer, !inboxSelection.isEmpty else { return }
        let ids = inboxSelection
        let rows = mixedInbox(
            entries: acceptGroup?.entries ?? [],
            notes: model.receivedNotes(for: peer)
        )
        let targets = rows.filter { ids.contains($0.id) }
        guard !targets.isEmpty else { return }
        requestDelete(count: targets.count) {
            targets.forEach { removeInboxRow($0) }
            inboxSelection.removeAll()
            inboxSelecting = false
        }
    }

    private func selectionBar(count: Int, onDelete: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Text(count > 0
                 ? String(format: DropL("已选 %lld 项"), count)
                 : DropL("点选要删除的内容"))
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(count > 0 ? Color.dropInk : Color.dropInk3)

            Spacer(minLength: 0)

            Button(action: onDelete) {
                Text(DropL("删除"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(count > 0 ? Color.white : Color.dropInk3)
                    .padding(.horizontal, 20)
                    .frame(height: 36)
                    .background(
                        Capsule(style: .continuous)
                            .fill(count > 0 ? Color.dropRed : Color.white.opacity(0.06))
                    )
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(count == 0)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .background(Color(dropHex: 0x14141A))
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(height: 0.5)
        }
    }

    @ViewBuilder
    private var deleteConfirmOverlay: some View {
        if let request = deleteRequest {
            ZStack {
                Color.black.opacity(0.55)
                    .ignoresSafeArea()
                    .onTapGesture { deleteRequest = nil }

                VStack(spacing: 6) {
                    Text(request.count > 1
                         ? String(format: DropL("删除选中的 %lld 项？"), request.count)
                         : DropL("删除这一项？"))
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(Color.dropInk)
                        .multilineTextAlignment(.center)
                        .padding(.top, 20)

                    Text(DropL("只删除这台设备上的副本，其余设备那份不受影响，删除后不能恢复。"))
                        .font(.system(size: 12))
                        .foregroundStyle(Color.dropInk3)
                        .multilineTextAlignment(.center)
                        .lineSpacing(3)
                        .padding(.horizontal, 18)
                        .padding(.top, 6)

                    HStack(spacing: 10) {
                        Button {
                            deleteRequest = nil
                        } label: {
                            Text(DropL("取消"))
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(Color.dropInk)
                                .frame(maxWidth: .infinity)
                                .frame(height: 42)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.07)))
                        }
                        .buttonStyle(.plain)

                        Button {
                            let action = request.action
                            deleteRequest = nil
                            action()
                        } label: {
                            Text(DropL("删除"))
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Color.white)
                                .frame(maxWidth: .infinity)
                                .frame(height: 42)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.dropRed))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 18)
                    .padding(.bottom, 16)
                }
                .frame(maxWidth: 300)
                .background(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(Color(dropHex: 0x1A1A20))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .stroke(Color.white.opacity(0.08), lineWidth: 0.5)
                )
                .padding(.horizontal, 40)
            }
            .transition(.opacity)
        }
    }

    /// 收件箱蒙层里点文件：先收起蒙层，再由 onDismiss 弹出操作面板，避免两个 sheet 撞车。
    private func openAcceptActions(_ entry: DropEntry) {
        acceptSheet = .actions(entry)
    }

    /// 收件箱：文字和文件按时间倒序混排。
    private func mixedInbox(entries: [DropEntry], notes: [DropNote]) -> [DropInboxRow] {
        let files = entries.map { DropInboxRow.file($0) }
        let texts = notes.map { DropInboxRow.note($0) }
        return (files + texts).sorted { $0.date > $1.date }
    }

    // MARK: - 设备切换浮层

    private func deviceMenu(current: DropPeer) -> some View {
        VStack(spacing: 0) {
            ForEach(model.devices) { peer in
                Button {
                    model.selectedPeerID = peer.id
                    closeDeviceMenu()
                } label: {
                    HStack(spacing: 10) {
                        DropDeviceGlyph(name: peer.name, size: 34, accented: peer.id == current.id)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.shortName(peer.name))
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(Color.dropInk)
                                .lineLimit(1)
                            HStack(spacing: 5) {
                                DropStatusDot(online: peer.isOnline)
                                Text(peer.isOnline ? peer.addressText : DropL("离线"))
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(Color.dropInk3)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 0)
                        if peer.id == current.id {
                            Image(systemName: "checkmark")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Color.dropGreen)
                        } else {
                            Text(DropL("切换"))
                                .font(.system(size: 10.5))
                                .foregroundStyle(Color(dropHex: 0x6F6F78))
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(peer.id == current.id ? Color.dropAccent.opacity(0.075) : Color.clear)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 8) {
                menuActionRow(
                    icon: "slider.horizontal.3",
                    title: phrase("管理设备", "Manage devices")
                ) {
                    closeDeviceMenu()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                        showDevices = true
                    }
                }

                menuActionRow(
                    icon: "gearshape",
                    title: phrase("设置", "Settings")
                ) {
                    closeDeviceMenu()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                        showSettings = true
                    }
                }
            }
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(Color.white.opacity(0.06))
                    .frame(height: 0.5)
                    .padding(.top, 2)
            }
        }
        .padding(7)
        .background(Color(dropHex: 0x1B1C22))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.white.opacity(0.09), lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(0.55), radius: 30, x: 0, y: 22)
    }

    /// 设备菜单底部并排的动作行：等宽平分，行高比列表项高 30pt。
    private func menuActionRow(
        icon: String,
        title: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                Text(title)
                    .font(.system(size: 12.5))
                    .lineLimit(1)
            }
            .foregroundStyle(Color.dropInk2)
            .frame(maxWidth: .infinity)
            .frame(height: 65)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func closeDeviceMenu() {
        showDeviceMenu = false
    }

    private func phrase(_ zh: String, _ en: String) -> String {
        model.appLanguage == "简体中文" ? zh : en
    }

    private func addSourceRow(
        icon: String,
        tint: Color,
        background: Color,
        title: String,
        subtitle: String,
        expands: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 16) {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(background)
                    .frame(width: 56, height: 56)
                    .overlay(
                        Image(systemName: icon)
                            .font(.system(size: 24, weight: .regular))
                            .foregroundStyle(tint)
                    )

                VStack(alignment: .leading, spacing: 4) {
                    Text(DropL(title))
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Color.dropInk)
                    Text(DropL(subtitle))
                        .font(.system(size: 13))
                        .foregroundStyle(Color(dropHex: 0x85858E))
                }

                Spacer(minLength: 0)

                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(dropHex: 0x5C5C65))
            }
            .padding(.horizontal, 18)
            .frame(minHeight: 92)
            .frame(maxHeight: expands ? .infinity : nil)
            .background(Color(dropHex: 0x16171C))
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(Color.white.opacity(0.055), lineWidth: 0.5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - 发送文字

    private var composeSheet: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(peer.map { String(format: DropL("发送给 %@"), model.shortName($0.name)) } ?? DropL("发送文字"))
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Color.dropInk)
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, 12)

            ZStack(alignment: .topLeading) {
                TextEditor(text: $composeText)
                    .font(.system(size: 15))
                    .foregroundStyle(Color.dropInk)
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)

                if composeText.isEmpty {
                    Text(DropL("在这里粘贴或输入文本…"))
                        .font(.system(size: 15))
                        .foregroundStyle(Color.dropInk3)
                        .padding(.horizontal, 17)
                        .padding(.vertical, 18)
                        .allowsHitTesting(false)
                }
            }
            .frame(minHeight: 160, maxHeight: .infinity)
            .background(Color(dropHex: 0x16171C))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.white.opacity(0.07), lineWidth: 0.5)
            )
            .padding(.horizontal, 20)

            HStack(spacing: 10) {
                Text(DropL("离开即清空，不留记录"))
                    .font(.system(size: 12))
                    .foregroundStyle(Color.dropInk3)
                Spacer(minLength: 8)
                Button(DropL("发送")) {
                    guard let peer else { return }
                    model.enqueueText(composeText, to: peer)
                    composeText = ""
                    showCompose = false
                }
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 22)
                .frame(height: 40)
                .background(Color.dropAccent)
                .clipShape(Capsule())
                .disabled(composeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .opacity(composeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.45 : 1)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
    }

    // MARK: - 接收文件操作

    @ViewBuilder
    private func acceptSheetView(_ sheet: AcceptSheet) -> some View {
        switch sheet {
        case .actions(let entry):
            DropAcceptActionSheet(
                entry: entry,
                onRename: {
                    acceptSheet = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                        acceptSheet = .rename(entry)
                    }
                },
                onSave: {
                    acceptSheet = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                        saveEntry(entry)
                    }
                },
                onDelete: {
                    acceptSheet = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                        acceptSheet = .delete(entry)
                    }
                }
            )
        case .rename(let entry):
            DropRenameFileSheet(entry: entry) { newName in
                if model.renameAcceptEntry(entry, to: newName) {
                    acceptSheet = nil
                }
            }
        case .delete(let entry):
            DropDeleteFileSheet(entry: entry) {
                model.removeAcceptEntry(entry)
                acceptSheet = nil
            }
        }
    }

    // MARK: - 保存到相册 / 文件

    /// 照片和视频默认进相册，其余文件走系统「存储到文件」。
    private func saveEntry(_ entry: DropEntry) {
        let ext = entry.ext.lowercased()
        if Self.photoExtensions.contains(ext) || Self.videoExtensions.contains(ext) {
            saveToPhotoLibrary(entry, isVideo: Self.videoExtensions.contains(ext))
        } else {
            exportEntry = entry
        }
    }

    private func saveToPhotoLibrary(_ entry: DropEntry, isVideo: Bool) {
        let url = model.fileURL(for: entry)
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                DispatchQueue.main.async { model.toast = DropL("没有相册写入权限，可在系统设置里打开") }
                return
            }
            PHPhotoLibrary.shared().performChanges {
                if isVideo {
                    PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
                } else {
                    PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: url)
                }
            } completionHandler: { success, _ in
                DispatchQueue.main.async {
                    model.toast = success ? DropL("已保存到相册") : DropL("保存到相册失败")
                }
            }
        }
    }

    private static let photoExtensions: Set<String> = [
        "jpg", "jpeg", "png", "heic", "heif", "gif", "webp", "tif", "tiff", "bmp"
    ]
    private static let videoExtensions: Set<String> = [
        "mov", "mp4", "m4v", "avi", "mkv", "3gp"
    ]

    // MARK: - 启动参数

    private func routeLaunchArgumentIfNeeded() {
        guard !didRouteLaunchArgument else { return }
        didRouteLaunchArgument = true
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-openOutbox") { showOutbox = true }
        if args.contains("-openPairing") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { showPairing = true }
        }

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if args.contains("-openFirstAccept") {
                segment = .accept
                if model.currentPeer == nil, let first = model.devices.first {
                    model.selectedPeerID = first.id
                }
                showInbox = true
            } else if args.contains("-openEntryActions") {
                if let first = acceptGroup?.entries.first {
                    acceptSheet = .actions(first)
                }
            } else if args.contains("-openDeviceMenu") {
                showDeviceMenu = true
            }
            #if DEBUG
            // 联调：-sendFile=<绝对路径> 启动后等设备就绪，直接入队一个文件，用于双端稳定性回归。
            if let raw = args.first(where: { $0.hasPrefix("-sendFile=") })?
                .dropFirst("-sendFile=".count),
               !raw.isEmpty {
                for _ in 0..<30 {
                    if let target = peer {
                        _ = model.enqueueFile(at: URL(fileURLWithPath: String(raw)), to: target)
                        break
                    }
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                }
            }
            // 联调：-sendText=<文字> 启动后等设备就绪，直接入队一条文本，用于双端稳定性回归。
            if let raw = args.first(where: { $0.hasPrefix("-sendText=") })?
                .dropFirst("-sendText=".count),
               !raw.isEmpty {
                for _ in 0..<30 {
                    if let target = peer {
                        model.enqueueText(String(raw), to: target)
                        break
                    }
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                }
            }
            #endif
        }
    }

    // MARK: - 相册导入

    private func importPhoto(_ item: PhotosPickerItem) async {
        guard let peer else { return }
        guard let data = try? await item.loadTransferable(type: Data.self) else {
            model.toast = "读取相册内容失败"
            return
        }
        let isVideo = item.supportedContentTypes.contains { $0.conforms(to: .movie) }
        let stamp = Self.stampFormatter.string(from: Date())
        let name = isVideo ? "VID_\(stamp)" : "IMG_\(stamp)"
        model.enqueuePhotoData(data, preferredName: name, isVideo: isVideo, to: peer)
    }

    private static let stampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd_HHmmss"
        return f
    }()
}

// MARK: - 顶部圆角

struct DropTopRoundedRectangle: Shape {
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        let path = UIBezierPath(
            roundedRect: rect,
            byRoundingCorners: [.topLeft, .topRight],
            cornerRadii: CGSize(width: radius, height: radius)
        )
        return Path(path.cgPath)
    }
}

// MARK: - Accept 操作面板

private struct DropAcceptActionSheet: View {
    let entry: DropEntry
    let onRename: () -> Void
    let onSave: () -> Void
    let onDelete: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            DropSheetHeader(title: entry.name, subtitle: DropFileMetaText.line(for: entry))

            DropActionCard {
                DropActionRow(title: "保存", icon: "square.and.arrow.down", action: onSave)
                DropActionRow(title: "重命名", icon: "pencil", action: onRename)
                DropActionRow(title: "删除", icon: "trash", role: .danger, showsDivider: false, action: onDelete)
            }

            DropSheetActions {
                DropSheetButton(title: "取消", style: .soft) { dismiss() }
            }

            Spacer(minLength: 0)
        }
    }
}

private struct DropRenameFileSheet: View {
    let entry: DropEntry
    let onSave: (String) -> Void

    @State private var draft: String
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    init(entry: DropEntry, onSave: @escaping (String) -> Void) {
        self.entry = entry
        self.onSave = onSave
        _draft = State(initialValue: entry.name)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            DropSheetHeader(
                title: "重命名",
                subtitle: "只改 iPhone 上的接收副本，发送方那份不受影响。"
            )

            TextField("文件名", text: $draft)
                .focused($focused)
                .font(.system(size: 15))
                .foregroundStyle(Color.dropInk)
                .padding(.horizontal, 12)
                .frame(height: 44)
                .background(Color.dropSheetRow)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(Color.white.opacity(0.08), lineWidth: 0.5)
                )
                .padding(.horizontal, 20)

            DropSheetActions {
                DropSheetButton(title: "保存", style: .primary) {
                    let value = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !value.isEmpty else { return }
                    onSave(value)
                }
                DropSheetButton(title: "取消", style: .ghost) { dismiss() }
            }

            Spacer(minLength: 0)
        }
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { focused = true }
        }
    }
}

private struct DropDeleteFileSheet: View {
    let entry: DropEntry
    let onDelete: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            DropSheetHeader(
                title: "删除这个文件？",
                subtitle: "只删除 iPhone 上的接收副本，发送方那份不受影响。"
            )

            DropSheetActions {
                DropSheetButton(title: "删除", style: .danger) { onDelete() }
                DropSheetButton(title: "取消", style: .ghost) { dismiss() }
            }

            Spacer(minLength: 0)
        }
    }
}

// MARK: - 待发送 / 收件行

/// 收件箱里的一条：文件或文字。
enum DropInboxRow: Identifiable {
    case file(DropEntry)
    case note(DropNote)

    var id: String {
        switch self {
        case .file(let entry): return "file-" + entry.id
        case .note(let note): return "note-" + note.id
        }
    }

    var date: Date {
        switch self {
        case .file(let entry): return entry.modified
        case .note(let note): return note.at
        }
    }

    var isNote: Bool {
        if case .note = self { return true }
        return false
    }
}

/// 待发送条目：文字显示正文，文件显示图标 + 名称 + 大小 + 进度。
struct DropOutboxRow: View {
    let item: DropOutboxItem
    var showsDivider = true
    var onRetry: () -> Void
    var onDelete: () -> Void

    private var sizeText: String {
        ByteCountFormatter.string(fromByteCount: item.byteCount, countStyle: .file)
    }

    var body: some View {
        HStack(alignment: .center, spacing: 11) {
            if item.isText {
                DropTextIcon()
            } else {
                DropFileIcon(ext: (item.fileName as NSString).pathExtension.lowercased())
            }

            VStack(alignment: .leading, spacing: 3) {
                if item.isText {
                    Text(item.text)
                        .font(.system(size: 13.5))
                        .foregroundStyle(Color.dropInk)
                        .lineLimit(4)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Button(action: item.state == .failed ? onRetry : {}) {
                        Text(item.stateHint)
                            .font(.system(size: 10.5))
                            .foregroundStyle(item.state == .failed ? Color.dropRed : Color.dropInk3)
                    }
                    .buttonStyle(.plain)
                    .disabled(item.state != .failed)
                } else {
                    Text(item.fileName)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(Color.dropInk)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(sizeText)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.dropInk3)
                }

                if item.state == .sending {
                    ProgressView(value: min(1, max(0, item.progress)))
                        .progressViewStyle(.linear)
                        .tint(Color.dropAccent)
                        .padding(.top, 3)
                }
            }

            Spacer(minLength: 6)

            if item.isText {
                DropCopyIconButton(text: item.text)
            } else {
                Button(action: item.state == .failed ? onRetry : {}) {
                    Text(item.stateHint)
                        .font(.system(size: 10.5))
                        .foregroundStyle(item.state == .failed ? Color.dropRed : Color.dropInk3)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 84, alignment: .trailing)
                }
                .buttonStyle(.plain)
                .disabled(item.state != .failed)
            }
        }
        .padding(.vertical, 8)
        .frame(minHeight: DropRowMetrics.height)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) {
            if showsDivider {
                Rectangle()
                    .fill(DropRowMetrics.divider)
                    .frame(height: DropRowMetrics.dividerHeight)
            }
        }
        .contextMenu {
            if item.state == .failed {
                Button(action: onRetry) {
                    Label(DropL("重试"), systemImage: "arrow.clockwise")
                }
            }
            Button(role: .destructive, action: onDelete) {
                Label(DropL("从待发送移除"), systemImage: "trash")
            }
        }
    }
}

/// 收件箱里的文字卡：类型图标、时间、正文、复制。
struct DropInboxNoteRow: View {
    let note: DropNote
    var showsDivider = true
    var showsActions = true
    @State private var copied = false

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        return f
    }()

    var body: some View {
        HStack(spacing: 11) {
            DropTextIcon()

            VStack(alignment: .leading, spacing: 4) {
                Text(note.body)
                    .font(.system(size: 13.5))
                    .foregroundStyle(Color.dropInk)
                    .lineLimit(4)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Text(Self.timeFormatter.string(from: note.at))
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.dropInk3)
            }

            Spacer(minLength: 6)

            if showsActions {
                DropCopyIconButton(text: note.body)
            }
        }
        .padding(.horizontal, 2)
        .frame(minHeight: DropRowMetrics.height)
        .overlay(alignment: .bottom) {
            if showsDivider {
                Rectangle()
                    .fill(DropRowMetrics.divider)
                    .frame(height: DropRowMetrics.dividerHeight)
            }
        }
    }
}


// MARK: - 左滑删除 / 多选

/// 左滑露出删除按钮，删除前由调用方弹二次确认。
struct DropSelectDot: View {
    let selected: Bool

    var body: some View {
        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
            .font(.system(size: 19))
            .foregroundStyle(selected ? Color.dropAccent : Color.dropInk3.opacity(0.55))
            .frame(width: 22)
    }
}

struct DropDeleteRequest: Identifiable {
    let id = UUID()
    let count: Int
    let action: () -> Void
}
