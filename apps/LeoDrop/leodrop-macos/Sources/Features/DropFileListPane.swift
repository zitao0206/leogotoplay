import LeogotoDropKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// 文件列表。
///
/// 一次只看一处，不混排：
/// - 点 **Share 下的在线设备**：只列已经投递给它的文件；
/// - 点 **Accept 下的某台设备**：只列它发给我的，落在 `Accept/<设备名>`；
/// - 点 **来源不明**：只列升级前收下、没记发送方的那些。
/// 想一次看全部就别指望这一栏——左边点了谁，这里就只回答谁。
struct DropFileListPane: View {
    @EnvironmentObject private var state: DropAppState

    @State private var selecting = false
    @State private var selection: Set<String> = []
    @State private var confirmDelete = false
    @State private var dropTargeted = false
    @State private var photoItems: [PhotosPickerItem] = []

    var body: some View {
        VStack(spacing: 0) {
            header
            if selecting { selectionBar }
            if state.selectedFolder == DropAppState.timedFolderKey {
                DropTimedList()
            } else {
                content
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // 最后一条定时投递揭示完，这一栏就没内容了，退回池子更合理。
        .confirmationDialog(
            "删除选中的 \(selection.count) 个文件？",
            isPresented: $confirmDelete,
            titleVisibility: .visible
        ) {
            Button(DropL("删除"), role: .destructive) { deleteSelected() }
            Button(DropL("取消"), role: .cancel) { selection.removeAll() }
        } message: {
            Text(DropL("不可撤销：池子里的原件会直接消失，已送达的设备不受影响。"))
        }
        .onChange(of: state.scope) { _ in
            selecting = false
            selection.removeAll()
        }
        .onChange(of: state.selectedFolder) { _ in
            selecting = false
            selection.removeAll()
        }
        .onChange(of: state.timed.hasSealedItems) { hasItems in
            if !hasItems, state.selectedFolder == DropAppState.timedFolderKey {
                state.select(folder: nil)
            }
        }
    }

    // MARK: - 顶部

    private var header: some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)

            if !state.filesInScope.isEmpty {
                if selecting {
                    Button(DropL("完成")) {
                        selecting = false
                        selection.removeAll()
                    }
                    .controlSize(.small)
                } else {
                    Button(DropL("选择")) { selecting = true }
                        .controlSize(.small)
                }
            }

            if !selecting {
                if isAcceptScope {
                    Button {
                        state.revealScopeFolder()
                    } label: {
                        pillLabel(DropL("在 Finder 中显示"), icon: "folder")
                    }
                    .buttonStyle(.plain)
                }

                // Share 已收进 App 内部，只有设备视角可以往里放；Accept 仍然只读。
                if isShareDeviceScope {
                    PhotosPicker(
                        selection: $photoItems,
                        maxSelectionCount: 20,
                        matching: .images
                    ) {
                        pillLabel(DropL("相册添加"), icon: "photo.on.rectangle")
                    }
                    .buttonStyle(.plain)
                    .help(DropL("从照片图库挑图片，投递给当前设备"))

                    Button {
                        state.importViaPanel()
                    } label: {
                        pillLabel(DropL("本地添加"), icon: "plus")
                    }
                    .buttonStyle(.plain)
                    .help(DropL("从 Finder 选文件，投递给当前设备"))
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 4)
        .onChange(of: photoItems) { items in
            guard !items.isEmpty, let deviceID = state.scope.shareDeviceID else { return }
            loadPhotos(items, to: deviceID)
        }
    }

    private func pillLabel(_ title: String, icon: String) -> some View {
        Label(title, systemImage: icon)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(.white)
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .background(Capsule().fill(Color.white.opacity(0.08)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
            .contentShape(Capsule())
    }

    /// 相册条目是异步取数据的：先读成 Data，再交给状态层落临时文件、导入池子。
    private func loadPhotos(_ items: [PhotosPickerItem], to deviceID: String) {
        photoItems = []
        Task {
            var photos: [(name: String, data: Data)] = []
            for (index, item) in items.enumerated() {
                guard let data = try? await item.loadTransferable(type: Data.self) else { continue }
                let ext = item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg"
                let stamp = Int(Date().timeIntervalSince1970)
                photos.append(("相册-\(stamp)-\(index + 1).\(ext)", data))
            }
            guard !photos.isEmpty else { return }
            state.importPhotoData(photos, to: deviceID)
        }
    }

    /// Share 下面的设备视角：可以拖入/添加，投递给当前设备。
    private var isShareDeviceScope: Bool {
        state.scope.shareDeviceID != nil
    }

    /// 只有 Accept 侧才有真实目录可以给用户看；Share 在 App 内部。
    private var isAcceptScope: Bool {
        state.isIncomingScope || state.scope.deviceID != nil
    }

    private var allSelected: Bool {
        let all = Set(state.filesInScope.map(\.id))
        return !all.isEmpty && selection == all
    }

    private func isDelivered(_ file: DropFile) -> Bool {
        guard let deviceID = state.scope.shareDeviceID else { return false }
        return state.library.isDelivered(file.relativePath, to: deviceID)
    }

    private var selectionBar: some View {
        HStack(spacing: 10) {
            Text(DropL("已选 %lld 条", count: selection.count))
                .font(.system(size: 11.5, weight: .medium))
            Spacer()
            Button(DropL(allSelected ? "取消全选" : "全选")) {
                let all = Set(state.filesInScope.map(\.id))
                selection = allSelected ? [] : all
            }
            .controlSize(.small)
            Button(DropL("删除"), role: .destructive) {
                guard !selection.isEmpty else { return }
                confirmDelete = true
            }
            .controlSize(.small)
            .disabled(selection.isEmpty)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
        .background(Color.primary.opacity(0.035))
        .overlay(alignment: .bottom) { Divider().opacity(0.4) }
    }

    private func copyFile(at url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects([url as NSURL])
    }

    private func revealFile(at url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else {
            state.revealScopeFolder()
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    private func deleteSelected() {
        let incoming = state.isIncomingScope
        for file in state.filesInScope where selection.contains(file.id) {
            try? state.library.remove(file, fromIncoming: incoming)
        }
        selection.removeAll()
        selecting = false
        state.selectedFileID = nil
    }

    // MARK: - 内容

    @ViewBuilder
    private var content: some View {
        if state.filesInScope.isEmpty, isShareDeviceScope {
            shareEmptyState
        } else if state.filesInScope.isEmpty, state.scope == .drop, state.selectedFolder == nil {
            emptyState
        } else {
            plainList(state.filesInScope, emptyTitle: emptyTitle)
                .onDrop(of: [UTType.fileURL.identifier], isTargeted: $dropTargeted) { providers in
                    handleDrop(providers)
                }
                .overlay {
                    if dropTargeted {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(DropTheme.accent.opacity(0.8), lineWidth: 1.5)
                            .padding(8)
                            .allowsHitTesting(false)
                    }
                }
        }
    }

    /// 拖进 Share 设备视图：读 URL，放进内部 Share，再投递给当前设备。
    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let deviceID = state.scope.shareDeviceID else { return false }
        Task {
            var urls: [URL] = []
            for provider in providers {
                if let url = await loadFileURL(from: provider) {
                    urls.append(url)
                }
            }
            state.importDroppedFiles(urls, to: deviceID)
        }
        return true
    }

    private func loadFileURL(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                if let data = item as? Data,
                   let url = URL(dataRepresentation: data, relativeTo: nil) {
                    continuation.resume(returning: url)
                } else if let url = item as? URL {
                    continuation.resume(returning: url)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    private func row(_ file: DropFile, inspectAsIncoming: Bool = false) -> some View {
        DropFileRow(
            file: file,
            url: inspectAsIncoming
                ? state.library.paths.acceptURL(forRelativePath: file.relativePath)
                : state.library.paths.url(forRelativePath: file.relativePath),
            incoming: inspectAsIncoming,
            selected: state.selectedFileID == file.id,
            onSelect: {
                state.selectedFileID = file.id
                state.selectingIncoming = inspectAsIncoming
            }
        )
    }

    private func plainList(_ files: [DropFile], emptyTitle: String) -> some View {
        Group {
            if files.isEmpty {
                VStack(spacing: 9) {
                    Image(systemName: "folder")
                        .font(.system(size: 30, weight: .light))
                        .foregroundStyle(.quaternary)
                    Text(emptyTitle)
                        .font(.system(size: 14, weight: .semibold))
                    Text(DropL("把文件拖进来，或从 Finder 拷入。"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    Button(DropL("在 Finder 中打开")) { state.revealRoot() }
                        .controlSize(.regular)
                        .padding(.top, 2)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(files) { file in
                            DropFileRow(
                                file: file,
                                url: state.isIncomingScope
                                    ? state.library.paths.acceptURL(forRelativePath: file.relativePath)
                                    : state.library.paths.url(forRelativePath: file.relativePath),
                                incoming: state.isIncomingScope,
                                delivered: isDelivered(file),
                                unsent: state.scope.shareDeviceID != nil && !isDelivered(file),
                                selecting: selecting,
                                selected: selecting && selection.contains(file.id),
                                onSelect: {
                                    if selecting {
                                        if selection.contains(file.id) {
                                            selection.remove(file.id)
                                        } else {
                                            selection.insert(file.id)
                                        }
                                    } else {
                                        state.selectedFileID = file.id
                                        state.selectingIncoming = state.isIncomingScope
                                    }
                                },
                                onCopy: {
                                    copyFile(
                                        at: state.isIncomingScope
                                            ? state.library.paths.acceptURL(forRelativePath: file.relativePath)
                                            : state.library.paths.url(forRelativePath: file.relativePath)
                                    )
                                },
                                onDelete: {
                                    selection = [file.id]
                                    confirmDelete = true
                                },
                                canReveal: !isShareDeviceScope,
                                onReveal: {
                                    revealFile(
                                        at: state.isIncomingScope
                                            ? state.library.paths.acceptURL(forRelativePath: file.relativePath)
                                            : state.library.paths.url(forRelativePath: file.relativePath)
                                    )
                                },
                                onResend: isShareDeviceScope ? { state.resend(file) } : nil
                            )
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 10)
                    .padding(.bottom, 16)
                }
            }
        }
    }

    private var shareEmptyState: some View {
        VStack(spacing: 9) {
            Image(systemName: "paperplane")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(.quaternary)
            Text(DropL("还没有投递文件"))
                .font(.system(size: 14, weight: .semibold))
            Text(DropL("把文件拖进这一栏，或点“添加”，会直接投递给当前设备。"))
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onDrop(of: [UTType.fileURL.identifier], isTargeted: $dropTargeted) { providers in
            handleDrop(providers)
        }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(DropTheme.accent.opacity(0.8), lineWidth: 1.5)
                    .padding(8)
                    .allowsHitTesting(false)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 9) {
            Image(systemName: "paperplane")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(.quaternary)
            Text(DropL("Share 在 App 内部"))
                .font(.system(size: 14, weight: .semibold))
            Text(DropL("在上方选择一台在线设备，再把文件拖到这一栏；文件会直接投递给它。"))
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 文案

    private var emptyTitle: String {
        if state.scope.shareDeviceID != nil { return DropL("还没有投递文件") }
        if state.scope.deviceID != nil { return DropL("这台设备还没发东西过来") }
        if state.isIncomingScope { return DropL("还没有收到东西") }
        return DropL("Share 里还没有东西")
    }
}

/// 一行文件。
struct DropFileRow: View {
    var file: DropFile
    /// 真文件位置：Share 里的走 Share 根，收下的走 Accept 根。
    var url: URL?
    /// 收进来的文件不参与「同步到几台」，状态列直接写「已收到」。
    var incoming: Bool = false
    /// Share 设备视角：这行是已经投递到当前设备的文件。
    var delivered: Bool = false
    /// Share 设备视角：这行还没投递到当前设备（对端离线或尚未发送）。
    var unsent: Bool = false
    var selecting: Bool = false
    var selected: Bool
    var onSelect: () -> Void
    var onCopy: () -> Void = {}
    var onDelete: () -> Void = {}
    var canReveal: Bool = true
    var onReveal: () -> Void = {}
    var onResend: (() -> Void)? = nil

    private var subtitle: String {
        "\(DropFormat.bytes(file.byteCount)) · \(DropFormat.cardTime(file.modifiedAt))"
    }

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 10) {
                DropFileThumbnail(
                    url: url,
                    fallbackIcon: file.systemImage,
                    fallbackColor: Color.secondary,
                    size: CGSize(width: 34, height: 34),
                    cornerRadius: 5
                )

                VStack(alignment: .leading, spacing: 2) {
                    Text(file.name)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(verbatim: subtitle)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 10)

                if incoming {
                    DropStatusBadge(
                        icon: "tray.and.arrow.down.fill",
                        text: DropL("已收到"),
                        color: DropTheme.positive
                    )
                } else if case .transferring = file.status {
                    DropStatusCell(status: file.status)
                } else if delivered {
                    DropStatusBadge(
                        icon: "checkmark.circle.fill",
                        text: DropL("已投递"),
                        color: DropTheme.positive
                    )
                } else if unsent {
                    DropStatusBadge(
                        icon: "clock",
                        text: DropUnsentText(),
                        color: DropTheme.warning
                    )
                } else {
                    DropStatusCell(status: file.status)
                }

                if selecting {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 15))
                        .foregroundStyle(selected ? DropTheme.accent : Color.secondary.opacity(0.6))
                        .frame(width: 18)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 46)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(DropTheme.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        selected ? DropTheme.accent : DropTheme.hairline,
                        lineWidth: selected ? 1.5 : 1
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(DropL("复制")) { onCopy() }
            Button(DropL("删除"), role: .destructive) { onDelete() }
            if canReveal {
                Button(DropL("在 Finder 中显示")) { onReveal() }
            }
            if let onResend {
                Divider()
                Button(DropL("再次投递")) { onResend() }
            }
        }
    }
}

/// 胶囊状态：和 LeoCool 列表右侧的圆角提示保持一致。
struct DropStatusBadge: View {
    var icon: String
    var text: String
    var color: Color

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 8.5, weight: .medium))
            Text(text)
                .font(.system(size: 9.5, weight: .medium))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Capsule().fill(color.opacity(0.10)))
        .overlay(Capsule().strokeBorder(color.opacity(0.22), lineWidth: 1))
        .lineLimit(1)
        .fixedSize()
    }
}

/// 状态列：六种状态各有图标与颜色，且永远带文字。
struct DropStatusCell: View {
    var status: DropFileStatus

    var body: some View {
        switch status {
        case .transferring(let progress):
            HStack(spacing: 6) {
                ProgressView(value: min(1, max(0, progress)))
                    .progressViewStyle(.linear)
                    .tint(DropTheme.warning)
                    .frame(width: 58)
                Text("\(Int(min(1, max(0, progress)) * 100))%")
                    .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
            }
            .foregroundStyle(DropTheme.warning)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(DropTheme.warning.opacity(0.10)))
            .overlay(Capsule().strokeBorder(DropTheme.warning.opacity(0.22), lineWidth: 1))
        case .synced(let count):
            DropStatusBadge(
                icon: count <= 1 ? "internaldrive" : "checkmark.circle.fill",
                text: DropL(count <= 1 ? "仅本机" : "已同步"),
                color: count <= 1 ? Color.white.opacity(0.55) : DropTheme.positive
            )
        case .awaitingPickup:
            DropStatusBadge(icon: "clock", text: DropL("待取"), color: DropTheme.warning)
        case .localMissing:
            DropStatusBadge(icon: "icloud.slash", text: DropL("本机无"), color: DropTheme.warning)
        case .archived:
            DropStatusBadge(icon: "archivebox", text: DropL("已归档"), color: Color.white.opacity(0.55))
        case .conflict:
            DropStatusBadge(icon: "exclamationmark.triangle.fill", text: DropL("冲突副本"), color: DropTheme.warning)
        }
    }
}
