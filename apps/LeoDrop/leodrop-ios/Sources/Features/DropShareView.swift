import SwiftUI
import PhotosUI
import Photos
import UIKit
import UniformTypeIdentifiers
import LeogotoDropKit

private enum DropSegment: String, CaseIterable {
    case share
    case accept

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

struct DropShareView: View {
    @EnvironmentObject private var model: DropAppModel

    @State private var showDeviceMenu = false
    @State private var showOutbox = false
    @State private var helpModes = false
    @State private var showTransferHelp = false
    @State private var showSendingModes = false
    @State private var afterDeviceMenu: DeviceAction?
    @State private var batchShare: BatchShare?
    private enum DeviceAction { case pair, manage }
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

    private var acceptGroup: DropAcceptGroup? {
        guard let peer else { return nil }
        return model.acceptGroups.first {
            model.peer(forAcceptFolder: $0.folderName)?.id == peer.id
        }
    }

    @State private var shareFilter: DropListFilter = .all
    @State private var inboxFilter: DropListFilter = .all

    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var segment: DropSegment = .launchDefault

    // 多选与二次确认删除
    @State private var shareSelecting = false
    @State private var inboxSelecting = false
    @State private var shareSelection: Set<String> = []
    @State private var inboxSelection: Set<String> = []
    @State private var deleteRequest: DropDeleteRequest?

    var body: some View {
        NavigationStack {
            home
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(isPresented: $showOutbox) { outboxPage }
                .navigationDestination(isPresented: $showSettings) {
                    DropSettingsView().navigationTitle(DropL("设置")).navigationBarTitleDisplayMode(.inline)
                }
                .navigationDestination(isPresented: $showDevices) {
                    DropDevicesView().navigationTitle(DropL("设备管理")).navigationBarTitleDisplayMode(.inline)
                }
        }
        .sheet(isPresented: $showDeviceMenu, onDismiss: {
            switch afterDeviceMenu {
            case .manage: showDevices = true
            case .pair: showPairing = true
            case nil: break
            }
            afterDeviceMenu = nil
        }) {
            if let peer {
                deviceMenu(current: peer)
                    .presentationDetents([.height(CGFloat(212 + min(model.devices.count, 4) * 68)), .large])
                    .presentationDragIndicator(.visible)
                    .presentationBackground(Color.dropSheet)
            }
        }
        .sheet(isPresented: $showCompose, onDismiss: { composeText = "" }) {
            composeSheet
                .presentationDetents([.height(300)])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(26)
                .presentationBackground(Color(dropHex: 0x0E0E12))
        }
        .sheet(isPresented: $showPairing) {
            DropPairingFlowSheet()
                .environmentObject(model)
                .presentationDetents([.fraction(0.62), .large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(22)
                .presentationBackground(Color.dropSheet)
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
            guard let target = peer else { return }
            Task {
                for item in items { await importPhoto(item, to: target) }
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
            cancelSelection()
            inboxFilter = .all
            shareFilter = .all
            acceptSheet = nil
            if showOutbox { showOutbox = false }
        }
        .task { routeLaunchArgumentIfNeeded() }
    }

    private var unread: Int {
        guard let peer else { return 0 }
        return model.unreadMessageCount(for: peer) + model.unreadFiles(in: acceptGroup)
    }

    private func openMailbox(_ target: DropSegment) {
        cancelSelection()
        inboxFilter = .all
        shareFilter = .all
        segment = target
        showOutbox = target == .share
    }

    private var transferTabs: some View {
        HStack(spacing: 0) {
            ForEach([DropSegment.share, .accept], id: \.self) { tab in
                let selected = segment == tab
                Button {
                    segment = tab
                } label: {
                    HStack(spacing: 5) {
                        Text(DropL(tab == .share ? "发送" : "接收"))
                        if tab == .accept && unread > 0 {
                            Text(unread > 99 ? "99+" : String(unread)).monospacedDigit()
                        }
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(selected ? Color.dropInk : Color.dropInk2)
                    .frame(maxWidth: .infinity, minHeight: 32 + 10 / displayScale)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .background {
            GeometryReader { proxy in
                Capsule()
                    .fill(Color.dropAccent.opacity(0.17))
                    .padding(2)
                    .frame(width: proxy.size.width / 2)
                    .offset(x: segment == .share ? 0 : proxy.size.width / 2)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: segment)
            }
        }
        .background(Color.dropCard, in: Capsule())
        .accessibilityElement(children: .contain)
        .accessibilityLabel(DropL("传输"))
    }

    private var home: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                Text(DropL("Drop")).font(.system(size: 23, weight: .bold))
                Spacer()
                Button { showSettings = true } label: {
                    Image(systemName: "gearshape").font(.title3)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel(DropL("设置"))
            }
            // 齿轮整体再往左收 5pt：原来贴着屏幕边缘，视觉上离右边太挤。
            .buttonStyle(.plain).padding(.leading, 18).padding(.trailing, 13)
            if let peer {
                deviceCard(peer)
            } else {
                DropPairCard(text: pairEntryText) { showDevices = true }
            }

            transferTabs
                .padding(.horizontal, 18)
                .onChange(of: segment) { _, _ in cancelSelection() }

            ZStack(alignment: .top) {
                if segment == .share {
                    ViewThatFits(in: .vertical) {
                        workspace(peer)
                        ScrollView { workspace(peer) }
                    }
                } else {
                    mailboxContent
                        .onAppear { markInboxRead() }
                        .onChange(of: unread) { _, _ in markInboxRead() }
                        .onChange(of: peer?.id) { _, _ in markInboxRead() }
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: segment)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .foregroundStyle(Color.dropInk)
        .background(Color.dropBg.ignoresSafeArea())
    }

    /// 设备卡第二行：在线状态 + 局域网地址。两台设备重名时，地址才认得出是哪一台。
    private func peerStatusText(_ peer: DropPeer) -> String {
        let status = DropL(peer.isOnline ? "在线" : "离线")
        guard let host = peer.host, !host.isEmpty else { return status }
        return "\(status) · \(host)"
    }

    private func deviceCard(_ peer: DropPeer) -> some View {        Button { showDeviceMenu = true } label: {
            HStack(spacing: 12) {
                DropDeviceBadgeView(
                    deviceID: peer.peerID ?? peer.id,
                    size: 40,
                    symbol: DropDeviceGlyph.symbol(for: peer.name)
                )
                VStack(alignment: .leading, spacing: 4) {
                    Text(peer.name).font(.headline).lineLimit(1).truncationMode(.middle)
                    HStack(spacing: 5) {
                        DropStatusDot(online: peer.isOnline)
                        Text(peerStatusText(peer))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }.font(.caption).foregroundStyle(Color.dropInk3)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.down").font(.subheadline).foregroundStyle(Color.dropInk2)
            }
            .padding(.horizontal, 16).frame(minHeight: 72).contentShape(Rectangle())
        }
        .accessibilityHint(DropL("选择设备"))
        .buttonStyle(.plain)
        .background(Color.dropCard, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(Color.dropLine, lineWidth: 0.5))
        .padding(.horizontal, 18)
    }

    private func workspace(_ peer: DropPeer?) -> some View {
        VStack(spacing: 12) {
            outboxEntry(peer, items: model.outboxList(for: peer))
                .buttonStyle(.plain)
                .background(Color.dropCard, in: RoundedRectangle(cornerRadius: 16))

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
                title: "发送相册照片和视频",
                subtitle: "从相册中选取"
            ) {
                showPhotoPicker = true
            }
        }
        .padding(.horizontal, 18).padding(.bottom, 12)
    }

    private func outboxEntry(_ peer: DropPeer?, items: [DropOutboxItem]) -> some View {
        let sending = items.first { $0.state == .sending }
        let failed = items.filter { $0.state == .failed }.count
        let active = items.filter { $0.state != .sent }.count
        return Button { openMailbox(.share) } label: {
            HStack(spacing: 8) {
                Image(systemName: failed > 0 ? "exclamationmark.circle" : "paperplane")
                    .foregroundStyle(failed > 0 ? Color.dropRed : Color.dropAccent)
                Text(DropL("待发送")).font(.subheadline.weight(.medium))
                Text(String(active)).monospacedDigit()
                Spacer(minLength: 4)
                if let sending {
                    ProgressView(value: min(max(sending.progress, 0), 1)).frame(maxWidth: 84)
                    Text(sending.progress.formatted(.percent.precision(.fractionLength(0))))
                } else if failed > 0 {
                    Text(String(format: DropL("%lld 项失败"), failed))
                } else if peer?.isOnline == false && active > 0 {
                    Text(DropL("上线后自动发送")).lineLimit(2)
                }
                Image(systemName: "chevron.right")
            }
            .font(.caption).foregroundStyle(Color.dropInk2)
            .padding(.horizontal, 16).frame(minHeight: 48).contentShape(Rectangle())
        }
    }

    private func modeExplanation(_ mode: DropTransferMode, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(DropL(mode.title)).font(.headline)
            Text(DropL(detail)).font(.body).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var sendingModesSheet: some View {
        NavigationStack {
            ScrollView { DropSendingModes().padding() }
                .background(Color.dropBg.ignoresSafeArea())
                .toolbar {
                    DropPlainToolbarItem(placement: .confirmationAction) {
                        Button(DropL("完成")) { showSendingModes = false; helpModes = false }
                    }
                }
        }
        .presentationDetents([.medium, .large])
    }

    private var outboxPage: some View {
        VStack(spacing: 0) {
            if let peer {
                Text(peer.name).font(.subheadline.weight(.medium))
                    .lineLimit(1).truncationMode(.middle).padding(.horizontal).padding(.top, 8)
                mailboxContent
            }
        }
        .background(Color.dropBg.ignoresSafeArea())
        .sheet(isPresented: $showSendingModes) { sendingModesSheet }
        .sheet(isPresented: $showTransferHelp) {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        modeExplanation(.lan, "两台设备需连接同一局域网。使用 Wi-Fi 时，信号越弱，传输速度和稳定性越容易受到影响。")
                        modeExplanation(.p2p, "类似 AirDrop，使用苹果系统的点对点连接。两台设备靠近并保持 Wi-Fi 和蓝牙开启，无需互联网或同一 Wi-Fi 网络。")
                        modeExplanation(.smart, "推荐日常使用。LeoDrop 同时尝试局域网和点对点连接，优先使用先连通的路径，无需手动切换。")
                        Button(DropL("更改传输方式")) { helpModes = true }
                            .foregroundStyle(Color.dropAccent)
                            .buttonStyle(.plain)
                            .frame(minHeight: 44)
                        Text(DropL("仅影响本机发送，不限制接收。"))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(20)
                }
                .background(Color.dropBg.ignoresSafeArea())
                .navigationTitle(DropL("传输帮助"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    DropPlainToolbarItem(placement: .confirmationAction) {
                        Button(DropL("完成")) { showTransferHelp = false }
                    }
                }
                .sheet(isPresented: $helpModes) { sendingModesSheet }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(selectionMode)
        .toolbar {
            ToolbarItem(placement: .principal) {
                if selectionMode {
                    Text(String(format: DropL("已选 %lld 项"), selectionCount)).font(.headline)
                } else {
                    Text(DropL("待发送")).font(.headline)
                }
            }
            if selectionMode {
                DropPlainToolbarItem(placement: .topBarTrailing) {
                    Button(DropL("取消")) { cancelSelection() }
                }
            } else {
                if #available(iOS 26.0, *) {
                    ToolbarItem(placement: .topBarTrailing) { transferHelpButton }
                        .sharedBackgroundVisibility(.hidden)
                } else {
                    ToolbarItem(placement: .topBarTrailing) { transferHelpButton }
                }
            }
        }
    }

    private var transferHelpButton: some View {
        Button { showTransferHelp = true } label: {
            Image(systemName: "questionmark.circle")
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.dropAccent)
        .accessibilityLabel(DropL("传输帮助"))
    }

    private var mailboxContent: some View {
        VStack(spacing: 0) {
            filterBar
            if segment == .share, !shareSelecting,
               model.outboxList(for: peer).contains(where: { shareFilter.matches(text: $0.isText) && $0.state == .failed && $0.pairingRevoked != true }) {
                Button { showSendingModes = true } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "info.circle")
                        Text(DropL("请检查传输方式，必要时更改后重试。"))
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                    }
                    .font(.subheadline)
                    .foregroundStyle(Color.dropAccent)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(Color.dropAccent.opacity(0.09))
                }
                .buttonStyle(.plain)

            }
            fileWorkspace
        }
        .onChange(of: visibleRowIDs) { _, ids in
            if selectionMode {
                if segment == .share { shareSelection.formIntersection(ids) }
                else { inboxSelection.formIntersection(ids) }
            }
        }
        .onDisappear { cancelSelection(); deleteRequest = nil }
        .sheet(item: $batchShare) { BatchActivity(items: $0.items) }
        .alert(deleteRequest.map { DropL("删除选中的 %lld 项？", count: $0.count) } ?? "",
            isPresented: Binding(get: { deleteRequest != nil }, set: { if !$0 { deleteRequest = nil } }),
            presenting: deleteRequest) { request in
                Button(DropL("删除"), role: .destructive) { request.action() }
                Button(DropL("取消"), role: .cancel) {}
            } message: { _ in
                Text(DropL("只删除这台设备上的副本，其余设备那份不受影响，删除后不能恢复。"))
            }
    }

    private func markInboxRead() {
        guard !showSettings, !showDevices, segment == .accept, let peer, unread > 0 else { return }
        model.markInboxRead(peer, group: acceptGroup)
    }

    private var filterBar: some View {
        HStack(spacing: 8) {
            Group {
                if segment == .accept {
                    ForEach(DropListFilter.allCases) { item in
                        filterChip(item.title, selected: inboxFilter == item) { inboxFilter = item }
                    }
                } else {
                    ForEach(DropListFilter.allCases, id: \.self) { item in
                        filterChip(item.title, selected: shareFilter == item) { shareFilter = item }
                    }
                }
            }
            .allowsHitTesting(!selectionMode)
            .accessibilityHidden(selectionMode)
            Spacer(minLength: 0)
            if !selectionMode {
                filterChip(DropL("选择"), selected: false) { beginSelection() }
                    .disabled(visibleRowIDs.isEmpty)
            } else {
                filterChip(DropL(allSelected ? "全不选" : "全选"), selected: true) {
                    toggleSelectAll()
                }
                .layoutPriority(1)
                .disabled(visibleRowIDs.isEmpty)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    private func filterChip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 13, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? Color.dropInk : Color.dropInk3)
                .padding(.horizontal, 14).frame(minHeight: 30)
                .background(selected ? Color.white.opacity(0.12) : Color.clear, in: Capsule())
                .overlay(Capsule().stroke(Color.white.opacity(0.1), lineWidth: 0.6))
        }.buttonStyle(.plain)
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
                        detail: "从首页发送的内容会在这里显示，送达后自动移除。"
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
                onDelete: { model.removeOutbox(item.id) }
            )
            .allowsHitTesting(!shareSelecting)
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
                    url: model.fileURL(for: entry),
                    entry: entry,
                    showsDivider: true,
                    onActions: { openAcceptActions(entry) }
                )
                .allowsHitTesting(!inboxSelecting)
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
            if segment == .accept {
                Button(DropL("取消")) { cancelSelection() }
                Button {
                    let items: [Any] = mixedInbox(entries: acceptGroup?.entries ?? [],
                        notes: peer.map { model.receivedNotes(for: $0) } ?? [])
                        .filter { inboxSelection.contains($0.id) }
                        .map { row -> Any in
                            switch row {
                            case .file(let file): return model.fileURL(for: file)
                            case .note(let note): return note.body
                            }
                        }
                    if !items.isEmpty { batchShare = BatchShare(items: items) }
                } label: {
                    Label(DropL("分享"), systemImage: "square.and.arrow.up")
                }.disabled(count == 0)
            }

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

    private func openAcceptActions(_ entry: DropEntry) {
        acceptSheet = .actions(entry)
    }

    /// 收件箱：文字和文件按时间倒序混排。
    private func mixedInbox(entries: [DropEntry], notes: [DropNote]) -> [DropInboxRow] {
        let files = entries.map { DropInboxRow.file($0) }
        let texts = notes.map { DropInboxRow.note($0) }
        return (files + texts).sorted { $0.date > $1.date }
    }

    private func deviceMenu(current: DropPeer) -> some View {
        let sorted = model.devices.sorted { a, b in
            if a.id == current.id || b.id == current.id { return a.id == current.id && b.id != current.id }
            return a.isOnline && !b.isOnline
        }
        return VStack(spacing: 12) {
            HStack {
                Text(DropL("选择设备")).font(.title3.bold())
                Spacer()
                Text(String(format: DropL("%lld 台在线"), model.onlinePeerCount))
                    .font(.subheadline).foregroundStyle(.secondary)
            }.padding(.horizontal, 20).padding(.top, 26)
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(sorted) { device in
                        Button {
                            if current.id != device.id {
                                UISelectionFeedbackGenerator().selectionChanged()
                                model.selectedPeerID = device.id
                            }
                            showDeviceMenu = false
                        } label: {
                            HStack(spacing: 12) {
                                DropDeviceBadgeView(
                                    deviceID: device.peerID ?? device.id,
                                    size: 38,
                                    symbol: DropDeviceGlyph.symbol(for: device.name)
                                )
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(device.name).font(.headline).lineLimit(1).truncationMode(.middle)
                                    HStack(spacing: 5) {
                                        DropStatusDot(online: device.isOnline)
                                        Text(DropL(device.isOnline ? "在线" : "离线"))
                                    }.font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if current.id == device.id {
                                    Image(systemName: "checkmark").foregroundStyle(Color.dropAccent)
                                }
                            }.padding(12).contentShape(Rectangle())
                        }
                        .accessibilityAddTraits(current.id == device.id ? .isSelected : [])
                    }
                }.padding(.horizontal, 8)
            }
            Divider()
            Button {
                afterDeviceMenu = .manage
                showDeviceMenu = false
            } label: {
                Label(DropL("管理设备"), systemImage: "slider.horizontal.3")
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .padding(.horizontal, 22)
        }.buttonStyle(.plain).padding(.bottom, 12)
    }

    private func addSourceRow(
        icon: String,
        tint: Color,
        background: Color,
        title: String,
        subtitle: String,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            guard peer != nil else {
                model.toast = DropL("还没有配对设备")
                return
            }
            action()
        } label: {
            HStack(spacing: 16) {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(background)
                    .frame(width: 44, height: 44)
                    .overlay(
                        Image(systemName: icon)
                            .font(.system(size: 20, weight: .regular))
                            .foregroundStyle(tint)
                    )

                VStack(alignment: .leading, spacing: 3) {
                    Text(DropL(title))
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.dropInk)
                    Text(DropL(subtitle))
                        .font(.system(size: 12.5))
                        .foregroundStyle(Color(dropHex: 0x85858E))
                }

                Spacer(minLength: 0)

                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(dropHex: 0x5C5C65))
            }
            .padding(.horizontal, 18)
            .frame(minHeight: 64)
            .frame(maxHeight: 112)
            .background(Color(dropHex: 0x16171C))
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(Color.white.opacity(0.055), lineWidth: 0.5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(peer == nil ? 0.55 : 1)
    }

    /// 配对入口卡片只有一行字：还没配过就是一句提示，配过就直接是动作名。
    private var pairEntryText: String {
        model.devices.isEmpty
            ? DropL("还没有配对任何设备，点击去配对设备。")
            : DropL("去配对设备")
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
                DropTextEditor(text: $composeText)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)

                if composeText.isEmpty {
                    Text(DropL("在这里粘贴或输入文本…"))
                        .font(.system(size: 15))
                        .foregroundStyle(Color.dropInk3)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 16)
                        .allowsHitTesting(false)
                }
            }
            .frame(height: 150)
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
                Button(DropL("取消")) {
                    UIApplication.shared.sendAction(
                        #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil
                    )
                    composeText = ""
                    showCompose = false
                }
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Color.dropInk2)
                .padding(.horizontal, 20)
                .frame(height: 40)
                .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 0.8))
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
        #if DEBUG
        if args.contains("-openSettingsSheet") { showSettings = true }
        #endif
        if args.contains("-openPairing") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { showPairing = true }
        }

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if args.contains("-openOutbox") {
                openMailbox(.share)
            } else if args.contains("-openFirstAccept") {
                segment = .accept
                if model.currentPeer == nil, let first = model.devices.first {
                    model.selectedPeerID = first.id
                }
                openMailbox(.accept)
            } else if args.contains("-openEntryActions") {
                if let first = acceptGroup?.entries.first {
                    acceptSheet = .actions(first)
                }
            } else if args.contains("-openDeviceMenu") {
                showDeviceMenu = true
            }
            #if DEBUG
            if args.contains("-selectMailboxRows"), showOutbox || segment == .accept {
                try? await Task.sleep(nanoseconds: 500_000_000)
                beginSelection()
                toggleSelectAll()
            }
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

    private func importPhoto(_ item: PhotosPickerItem, to peer: DropPeer) async {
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
    @State private var showActions = false
    let item: DropOutboxItem
    var showsDivider = true
    var onRetry: () -> Void
    var onDelete: () -> Void

    private var sizeText: String {
        DropByteCountText(item.byteCount)
    }

    var body: some View {
        HStack(alignment: .center, spacing: 11) {
            if item.isText {
                DropTextIcon()
            } else {
                DropFileIcon(ext: (item.fileName as NSString).pathExtension.lowercased(),
                             url: item.storedPath.isEmpty ? nil : URL(fileURLWithPath: item.storedPath))
            }

            VStack(alignment: .leading, spacing: 3) {
                if item.isText {
                    Text(item.text)
                        .font(.system(size: 13.5))
                        .foregroundStyle(Color.dropInk)
                        .lineLimit(4)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    if item.state != .failed {
                        Text(item.stateHint).font(.caption2).foregroundStyle(Color.dropInk3)
                    }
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

            if item.state == .failed {
                Button(action: onRetry) {
                    HStack(spacing: 6) {
                        Text(item.stateHint)
                            .font(.caption)
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 100, alignment: .trailing)
                        Image(systemName: "arrow.clockwise").font(.body.weight(.medium))
                    }
                    .foregroundStyle(Color.dropRed)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.stateHint + ", " + DropL("重试"))
            } else if !item.isText {
                Text(item.stateHint)
                    .font(.caption2)
                    .foregroundStyle(Color.dropInk3)
                    .frame(maxWidth: 84, alignment: .trailing)
            }
            if item.isText {
                DropCopyIconButton(text: item.text)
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
        .contentShape(Rectangle())
        .onLongPressGesture(minimumDuration: 0.45) { showActions = true }
        .sheet(isPresented: $showActions) {
            VStack(spacing: 10) {
                Text(item.isText ? item.text : item.fileName)
                    .font(.headline).lineLimit(1).truncationMode(.middle)
                DropSheetButton(title: "重试", style: .primary, isDisabled: item.state == .sent) {
                    showActions = false
                    onRetry()
                }
                DropSheetButton(title: "删除", style: .danger) {
                    showActions = false
                    onDelete()
                }
                DropSheetButton(title: "取消") { showActions = false }
            }
            .padding(20)
            .presentationDetents([.height(260)])
            .presentationBackground(Color.dropSheet)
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

private struct BatchShare: Identifiable {
    let id = UUID()
    let items: [Any]
}

private struct BatchActivity: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
