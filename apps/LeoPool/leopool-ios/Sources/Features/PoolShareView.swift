import SwiftUI
import PhotosUI
import UIKit
import UniformTypeIdentifiers
import LeogotoPoolKit

private enum PoolPoolSegment: String, CaseIterable {
    case share
    case accept
    case message

    var title: String {
        switch self {
        case .share: return PoolLocalization.text("发送")
        case .accept: return PoolLocalization.receiveText()
        case .message: return PoolLocalization.text("消息")
        }
    }

    static var launchDefault: PoolPoolSegment {
        let args = ProcessInfo.processInfo.arguments
        if let index = args.firstIndex(of: "-startPoolSegment"), index + 1 < args.count,
           let parsed = PoolPoolSegment(rawValue: args[index + 1]) {
            return parsed
        }
        return .share
    }
}

private struct DeviceSwitcherFrameKey: PreferenceKey {
    static var defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        value = nextValue()
    }
}

/// 单设备工作台：设备头部、Share / Accept、当前设备的文件列表。
struct PoolShareView: View {
    @EnvironmentObject private var model: PoolAppModel

    @State private var segment: PoolPoolSegment = .launchDefault
    @State private var showDeviceMenu = false
    @State private var deviceSwitcherFrame: CGRect = .zero
    @State private var showAddSheet = false
    @State private var showPairing = false
    @State private var showSettings = false
    @State private var showDevices = false
    @State private var showPhotoPicker = false
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showFileImporter = false
    @State private var acceptSheet: AcceptSheet?
    @State private var exportEntry: PoolEntry?
    @State private var didRouteLaunchArgument = false

    private enum AcceptSheet: Identifiable {
        case actions(PoolEntry)
        case rename(PoolEntry)
        case delete(PoolEntry)

        var id: String {
            switch self {
            case .actions(let entry): return "actions-\(entry.id)"
            case .rename(let entry): return "rename-\(entry.id)"
            case .delete(let entry): return "delete-\(entry.id)"
            }
        }

        var entry: PoolEntry {
            switch self {
            case .actions(let entry), .rename(let entry), .delete(let entry): return entry
            }
        }
    }

    private var peer: PoolPeer? { model.currentPeer }

    private var shareEntries: [PoolEntry] {
        guard let peer else { return [] }
        return model.deliveredEntries(for: peer)
    }

    private var acceptGroup: PoolAcceptGroup? {
        guard let peer else { return nil }
        return model.acceptGroups.first {
            model.peer(forAcceptFolder: $0.folderName)?.id == peer.id
        }
    }

    private var canAdd: Bool {
        // 真机上设备常常显示离线；加文件不该被在线状态挡住，先落 Share，上线后再投递。
        segment == .share && !showDeviceMenu
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.poolBg.ignoresSafeArea()

            VStack(spacing: 0) {
                // 标题靠左，在线设备入口放在顶栏正中间，设置收在右上角。
                ZStack {
                    HStack {
                        Text(PoolL("池子"))
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(Color.poolInk)
                        Spacer(minLength: 0)
                        Button {
                            showSettings = true
                        } label: {
                            Image(systemName: "gearshape")
                                .font(.system(size: 16, weight: .medium))
                                .foregroundStyle(Color.poolInk2)
                                .frame(width: 32, height: 32)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Settings")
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
                                            value: proxy.frame(in: .named("poolRoot"))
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
                    PoolEmptyState(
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
        .overlay(alignment: .bottomTrailing) {
            if canAdd {
                fab
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }
        }
        .coordinateSpace(name: "poolRoot")
        .onPreferenceChange(DeviceSwitcherFrameKey.self) { deviceSwitcherFrame = $0 }
        .animation(.easeOut(duration: 0.16), value: showDeviceMenu)
        .animation(.easeOut(duration: 0.16), value: segment)
        .sheet(isPresented: $showAddSheet) {
            addSheet
                .presentationDetents([.fraction(0.9)])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(30)
                .presentationBackground(Color(poolHex: 0x0E0E12))
        }
        .sheet(isPresented: $showPairing) {
            PoolPairingFlowSheet()
                .environmentObject(model)
                .presentationDetents([.fraction(0.47)])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(22)
                .presentationBackground(Color.poolSheet)
        }
        .sheet(isPresented: $showSettings) {
            PoolSettingsView()
                .environmentObject(model)
                .presentationDetents([.fraction(0.94)])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(22)
                .presentationBackground(Color.poolBg)
        }
        .sheet(isPresented: $showDevices) {
            PoolDevicesView()
                .environmentObject(model)
                .presentationDetents([.fraction(0.94)])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(22)
                .presentationBackground(Color.poolBg)
        }
        .sheet(item: $acceptSheet) { sheet in
            acceptSheetView(sheet)
                .presentationDetents([.fraction(0.5)])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(22)
                .presentationBackground(Color.poolSheet)
        }
        .sheet(item: $exportEntry) { entry in
            PoolExportSheet(url: model.fileURL(for: entry))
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
            if case .success(let urls) = result {
                for url in urls { _ = model.importExternalFile(at: url) }
            }
        }
        .onChange(of: model.selectedPeerID) { _, _ in
            if acceptSheet != nil { acceptSheet = nil }
        }
        .task { routeLaunchArgumentIfNeeded() }
    }

    // MARK: - 工作台

    private func workspace(for peer: PoolPeer) -> some View {
        VStack(spacing: 0) {
            deviceBar(peer)
            poolTabs(for: peer)

            if segment == .message {
                PoolMessageThreadView(peer: peer)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            } else {
                fileWorkspace
            }
        }
        // 单页结构：设备头、分段栏和内容直接铺满全屏，不再套圆角卡片。
        .background(Color.poolCard)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .simultaneousGesture(tabSwipeGesture)
    }

    private func toggleDeviceMenu() {
        guard !model.devices.isEmpty else {
            showPairing = true
            return
        }
        showDeviceMenu.toggle()
    }

    private func deviceBar(_ peer: PoolPeer) -> some View {
        HStack(spacing: 10) {
            PoolDeviceGlyph(name: peer.name, size: 38)

            VStack(alignment: .leading, spacing: 3) {
                Text(model.shortName(peer.name))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.poolInk)
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: 5) {
                    PoolStatusDot(online: peer.isOnline)
                    Text(statusLine(peer))
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.poolInk3)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private var switcher: some View {
        HStack(spacing: 6) {
            Text(switcherText)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.poolInk2)
                .lineLimit(1)
            Image(systemName: "chevron.down")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Color.poolLabel)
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
        return String(format: PoolL(format), count)
    }

    private func statusLine(_ peer: PoolPeer) -> String {
        peer.isOnline ? PoolL("在线 · 同一局域网") : PoolL("离线")
    }

    private func poolTabs(for peer: PoolPeer) -> some View {
        HStack(spacing: 0) {
            poolTab(.share, count: model.deliveredCount(for: peer))
            poolTab(.accept, count: acceptGroup?.entries.count ?? 0)
            poolTab(.message, count: model.unreadMessageCount(for: peer) > 0
                    ? model.unreadMessageCount(for: peer)
                    : nil)
        }
        .padding(.horizontal, 14)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.white.opacity(0.07))
                .frame(height: 0.5)
        }
    }

    private func poolTab(_ item: PoolPoolSegment, count: Int?) -> some View {
        let selected = segment == item
        return Button {
            guard segment != item else { return }
            withAnimation(.easeOut(duration: 0.16)) { segment = item }
        } label: {
            VStack(spacing: 4) {
                HStack(spacing: 5) {
                    Text(item.title)
                        .font(.system(size: 13, weight: selected ? .semibold : .regular))
                        .foregroundStyle(selected ? Color.poolInk : Color.poolInk3)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)

                    if let count {
                        Text("\(count)")
                            .font(.system(size: 12, weight: selected ? .medium : .regular).monospacedDigit())
                            .foregroundStyle(selected ? Color.poolInk : Color.poolInk3)
                    }
                }
                .fixedSize(horizontal: true, vertical: false)

                Capsule()
                    .fill(selected ? Color.poolAccent : Color.clear)
                    .frame(height: 2)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private var tabSwipeGesture: some Gesture {
        DragGesture(minimumDistance: 24)
            .onEnded { value in
                let dx = value.translation.width
                let dy = value.translation.height
                guard abs(dx) > 56, abs(dx) > abs(dy) * 1.4 else { return }

                let order: [PoolPoolSegment] = [.share, .accept, .message]
                guard let index = order.firstIndex(of: segment) else { return }
                let target = dx < 0 ? index + 1 : index - 1
                guard order.indices.contains(target) else { return }

                withAnimation(.easeOut(duration: 0.2)) {
                    segment = order[target]
                }
            }
    }

    @ViewBuilder
    private var fileWorkspace: some View {
        VStack(spacing: 0) {
            ScrollView {
                LazyVStack(spacing: 0) {
                    if let error = model.rootsError {
                        Text(error)
                            .font(.system(size: 11))
                            .foregroundStyle(Color.poolRed)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.bottom, 10)
                    }

                    if segment == .share {
                        shareList
                    } else if segment == .accept {
                        acceptList
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, 2)
                .padding(.bottom, canAdd ? 88 : 15)
            }
            .scrollIndicators(.hidden)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if segment == .share, !shareEntries.isEmpty {
                PoolCaption(text: "长按文件可以重新发送或删除；发送失败的文件也会留在这里。")
                    .multilineTextAlignment(.leading)
                    .padding(.horizontal, 14)
                    .padding(.trailing, 72)
                    .padding(.top, 10)
                    .padding(.bottom, 14)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if segment == .accept, !(acceptGroup?.entries.isEmpty ?? true) {
                PoolCaption(text: "长按文件或点 ···，可以重命名、另存为或删除本机接收副本。")
                    .multilineTextAlignment(.leading)
                    .padding(.horizontal, 14)
                    .padding(.top, 10)
                    .padding(.bottom, 14)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color.poolSelected)
    }

    @ViewBuilder
    private var shareList: some View {
        if shareEntries.isEmpty {
            PoolEmptyState(
                icon: "paperplane",
                title: "还没有投递给这台设备",
                detail: "点右下角 +，文件会落到 Share，并自动投递给当前在线设备。"
            )
        } else {
            ForEach(Array(shareEntries.enumerated()), id: \.element.id) { index, entry in
                PoolWorkspaceFileRow(
                    entry: entry,
                    showsDivider: index < shareEntries.count - 1,
                    onRetry: { model.retry(entry) }
                )
                .contextMenu {
                    if let peer {
                        Button {
                            model.resend(entry, to: peer)
                        } label: {
                            Label(PoolL("重新发送"), systemImage: "paperplane")
                        }
                    }
                    Button(role: .destructive) {
                        model.remove(entry)
                    } label: {
                        Label(PoolL("删除"), systemImage: "trash")
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var acceptList: some View {
        let entries = acceptGroup?.entries ?? []
        if entries.isEmpty {
            PoolEmptyState(
                icon: "tray.and.arrow.down",
                title: "还没有收到文件",
                detail: "这台设备发来的文件会按发送方出现在这里。"
            )
        } else {
            ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                PoolWorkspaceFileRow(
                    entry: entry,
                    showsDivider: index < entries.count - 1,
                    onActions: { acceptSheet = .actions(entry) }
                )
                .onLongPressGesture(minimumDuration: 0.48) {
                    acceptSheet = .actions(entry)
                }
            }
        }
    }

    // MARK: - 设备切换浮层

    private func deviceMenu(current: PoolPeer) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(phrase("已配对设备", "Paired devices"))
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.45)
                    .foregroundStyle(Color(poolHex: 0x6F6F78))
                Spacer()
                Text(phrase("\(model.devices.count) 台已配对", "\(model.devices.count) paired"))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.poolGreen)
            }
            .padding(.horizontal, 7)
            .padding(.top, 3)
            .padding(.bottom, 7)

            ForEach(model.devices) { peer in
                Button {
                    model.selectedPeerID = peer.id
                    closeDeviceMenu()
                } label: {
                    HStack(spacing: 10) {
                        PoolDeviceGlyph(name: peer.name, size: 34, accented: peer.id == current.id)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.shortName(peer.name))
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(Color.poolInk)
                                .lineLimit(1)
                            HStack(spacing: 5) {
                                PoolStatusDot(online: peer.isOnline)
                                Text(peer.isOnline ? peer.addressText : PoolL("离线"))
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(Color.poolInk3)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 0)
                        if peer.id == current.id {
                            Image(systemName: "checkmark")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Color.poolGreen)
                        } else {
                            Text(PoolL("切换"))
                                .font(.system(size: 10.5))
                                .foregroundStyle(Color(poolHex: 0x6F6F78))
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(peer.id == current.id ? Color.poolAccent.opacity(0.075) : Color.clear)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            Button {
                closeDeviceMenu()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                    showPairing = true
                }
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .semibold))
                    Text(PoolL("配对新设备"))
                        .font(.system(size: 12.5))
                    Spacer()
                }
                .foregroundStyle(Color.poolInk2)
                .padding(.horizontal, 9)
                .padding(.top, 10)
                .padding(.bottom, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(Color.white.opacity(0.06))
                    .frame(height: 0.5)
                    .padding(.top, 4)
            }

            // 底部 Tab 删除后，设备详情（重命名、解除配对、按地址直连）从这里进。
            Button {
                closeDeviceMenu()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                    showDevices = true
                }
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 12, weight: .semibold))
                    Text(phrase("管理设备", "Manage devices"))
                        .font(.system(size: 12.5))
                    Spacer()
                }
                .foregroundStyle(Color.poolInk2)
                .padding(.horizontal, 9)
                .padding(.bottom, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Text(phrase("显示全部已配对设备；离线设备上线后会自动同步。",
                        "All paired devices are shown. Offline devices sync when they come online."))
                .font(.system(size: 10))
                .foregroundStyle(Color(poolHex: 0x5F5F67))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 9)
                .padding(.bottom, 4)
        }
        .padding(7)
        .background(Color(poolHex: 0x1B1C22))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.white.opacity(0.09), lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(0.55), radius: 30, x: 0, y: 22)
    }

    private func closeDeviceMenu() {
        showDeviceMenu = false
    }

    private func phrase(_ zh: String, _ en: String) -> String {
        model.appLanguage == "简体中文" ? zh : en
    }

    // MARK: - FAB

    private var fab: some View {
        Button {
            showAddSheet = true
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 25, weight: .regular))
                .foregroundStyle(.white)
                .frame(width: 60, height: 60)
                .background(Color.poolAccent)
                .clipShape(Circle())
                .shadow(color: Color.poolAccent.opacity(0.42), radius: 18, x: 0, y: 10)
                .shadow(color: .black.opacity(0.32), radius: 10, x: 0, y: 3)
        }
        .buttonStyle(.plain)
        .padding(.trailing, 22)
        .padding(.bottom, 18)
        .accessibilityLabel(PoolL("添加文件"))
    }

    // MARK: - 放进池子

    private var addSheet: some View {
        VStack(alignment: .leading, spacing: 0) {

            VStack(alignment: .leading, spacing: 12) {
                Text(PoolL("放进池子"))
                    .font(.system(size: 25, weight: .bold))
                    .tracking(-0.5)
                    .foregroundStyle(Color.poolInk)
                Text(PoolL("文件落到 LeoPool/Share，自动投递给当前在线的配对设备。"))
                    .font(.system(size: 14))
                    .foregroundStyle(Color(poolHex: 0x8C8C95))
                    .lineSpacing(3)
            }
            .padding(.horizontal, 24)
            .padding(.top, 18)
            .padding(.bottom, 22)

            VStack(spacing: 12) {
                addSourceRow(
                    icon: "photo.on.rectangle",
                    tint: Color(poolHex: 0xB49BFF),
                    background: Color(poolHex: 0x8B5CF6).opacity(0.16),
                    title: "从相册选",
                    subtitle: "照片和视频"
                ) {
                    showAddSheet = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) { showPhotoPicker = true }
                }

                addSourceRow(
                    icon: "folder",
                    tint: Color(poolHex: 0xE8AE55),
                    background: Color(poolHex: 0xF5A623).opacity(0.13),
                    title: "从「文件」选",
                    subtitle: "任意文件"
                ) {
                    showAddSheet = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) { showFileImporter = true }
                }
            }
            .padding(.horizontal, 18)

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func addSourceRow(
        icon: String,
        tint: Color,
        background: Color,
        title: String,
        subtitle: String,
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
                    Text(PoolL(title))
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Color.poolInk)
                    Text(PoolL(subtitle))
                        .font(.system(size: 13))
                        .foregroundStyle(Color(poolHex: 0x85858E))
                }

                Spacer(minLength: 0)

                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(poolHex: 0x5C5C65))
            }
            .padding(.horizontal, 18)
            .frame(minHeight: 92)
            .background(Color(poolHex: 0x16171C))
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(Color.white.opacity(0.055), lineWidth: 0.5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - 接收文件操作

    @ViewBuilder
    private func acceptSheetView(_ sheet: AcceptSheet) -> some View {
        switch sheet {
        case .actions(let entry):
            PoolAcceptActionSheet(
                entry: entry,
                onRename: {
                    acceptSheet = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                        acceptSheet = .rename(entry)
                    }
                },
                onSaveAs: {
                    acceptSheet = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                        exportEntry = entry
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
            PoolRenameFileSheet(entry: entry) { newName in
                if model.renameAcceptEntry(entry, to: newName) {
                    acceptSheet = nil
                }
            }
        case .delete(let entry):
            PoolDeleteFileSheet(entry: entry) {
                model.removeAcceptEntry(entry)
                acceptSheet = nil
            }
        }
    }

    // MARK: - 启动参数

    private func routeLaunchArgumentIfNeeded() {
        guard !didRouteLaunchArgument else { return }
        didRouteLaunchArgument = true
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-openAdd") { showAddSheet = true }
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
            } else if args.contains("-openDeviceMenu") {
                showDeviceMenu = true
            }
        }
    }

    // MARK: - 相册导入

    private func importPhoto(_ item: PhotosPickerItem) async {
        guard let data = try? await item.loadTransferable(type: Data.self) else {
            model.toast = "读取相册内容失败"
            return
        }
        let isVideo = item.supportedContentTypes.contains { $0.conforms(to: .movie) }
        let stamp = Self.stampFormatter.string(from: Date())
        let name = isVideo ? "VID_\(stamp)" : "IMG_\(stamp)"
        model.importPhotoData(data, preferredName: name, isVideo: isVideo)
    }

    private static let stampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd_HHmmss"
        return f
    }()
}

// MARK: - 顶部圆角

struct PoolTopRoundedRectangle: Shape {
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

private struct PoolAcceptActionSheet: View {
    let entry: PoolEntry
    let onRename: () -> Void
    let onSaveAs: () -> Void
    let onDelete: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PoolSheetHeader(title: entry.name, subtitle: PoolFileMetaText.line(for: entry))

            PoolActionCard {
                PoolActionRow(title: "重命名", icon: "pencil", action: onRename)
                PoolActionRow(title: "另存为...", icon: "square.and.arrow.down", action: onSaveAs)
                PoolActionRow(title: "删除", icon: "trash", role: .danger, showsDivider: false, action: onDelete)
            }

            PoolSheetActions {
                PoolSheetButton(title: "取消", style: .soft) { dismiss() }
            }

            Spacer(minLength: 0)
        }
    }
}

private struct PoolRenameFileSheet: View {
    let entry: PoolEntry
    let onSave: (String) -> Void

    @State private var draft: String
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    init(entry: PoolEntry, onSave: @escaping (String) -> Void) {
        self.entry = entry
        self.onSave = onSave
        _draft = State(initialValue: entry.name)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PoolSheetHeader(
                title: "重命名",
                subtitle: "只改 iPhone 上的接收副本，发送方那份不受影响。"
            )

            TextField("文件名", text: $draft)
                .focused($focused)
                .font(.system(size: 15))
                .foregroundStyle(Color.poolInk)
                .padding(.horizontal, 12)
                .frame(height: 44)
                .background(Color.poolSheetRow)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(Color.white.opacity(0.08), lineWidth: 0.5)
                )
                .padding(.horizontal, 20)

            PoolSheetActions {
                PoolSheetButton(title: "保存", style: .primary) {
                    let value = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !value.isEmpty else { return }
                    onSave(value)
                }
                PoolSheetButton(title: "取消", style: .ghost) { dismiss() }
            }

            Spacer(minLength: 0)
        }
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { focused = true }
        }
    }
}

private struct PoolDeleteFileSheet: View {
    let entry: PoolEntry
    let onDelete: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PoolSheetHeader(
                title: "删除这个文件？",
                subtitle: "只删除 iPhone 上的接收副本，发送方那份不受影响。"
            )

            PoolSheetActions {
                PoolSheetButton(title: "删除", style: .danger) { onDelete() }
                PoolSheetButton(title: "取消", style: .ghost) { dismiss() }
            }

            Spacer(minLength: 0)
        }
    }
}
