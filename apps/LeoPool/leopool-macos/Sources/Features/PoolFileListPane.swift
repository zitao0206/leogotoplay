import LeogotoPoolKit
import SwiftUI

/// 文件列表。
///
/// 一次只看一处，不混排：
/// - 点 **我的 Share**：只列 `~/LeoPool/Share` 里的东西，我要分享给别人的；
/// - 点 **某台设备**：只列它发给我的，落在 `Accept/<设备名>`；
/// - 点 **来源不明**：只列升级前收下、没记发送方的那些。
/// 想一次看全部就别指望这一栏——左边点了谁，这里就只回答谁。
struct PoolFileListPane: View {
    @EnvironmentObject private var state: PoolAppState

    @State private var selecting = false
    @State private var selection: Set<String> = []
    @State private var confirmDelete = false

    var body: some View {
        VStack(spacing: 0) {
            header
            if selecting { selectionBar }
            if state.selectedFolder == PoolAppState.timedFolderKey {
                PoolTimedList()
            } else {
                columnHeader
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
            Button("删除", role: .destructive) { deleteSelected() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("不可撤销：池子里的原件会直接消失，已送达的设备不受影响。")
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
            if !hasItems, state.selectedFolder == PoolAppState.timedFolderKey {
                state.select(folder: nil)
            }
        }
    }

    // MARK: - 顶部

    private var header: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text(scopeTitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Text(listTitle)
                .font(.system(size: 19, weight: .semibold))

            HStack(spacing: 6) {
                Text(localPathLine)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 8)
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 6) {
                if !state.filesInScope.isEmpty {
                    if selecting {
                        Button("完成") {
                            selecting = false
                            selection.removeAll()
                        }
                        .controlSize(.small)
                    } else {
                        Button("选择") { selecting = true }
                            .controlSize(.small)
                    }
                }

                if !selecting {
                    Button {
                        state.revealScopeFolder()
                    } label: {
                        Label("在 Finder 中显示", systemImage: "folder")
                    }
                    .controlSize(.small)

                    // 只有「我的 Share」允许往里放；收件区是只读快照，不出现添加入口。
                    if isShareRoot {
                        Button {
                            state.importViaPanel()
                        } label: {
                            Label("添加", systemImage: "plus")
                        }
                        .controlSize(.small)
                    }
                }
            }
            .padding(.trailing, 14)
            .padding(.top, 14)
        }
    }

    /// 只有「我的 Share」根可以手动放文件；收件区一律只读。
    private var isShareRoot: Bool {
        state.scope == .pool && !state.isIncomingScope && state.selectedFolder == nil
    }

    private var allSelected: Bool {
        let all = Set(state.filesInScope.map(\.id))
        return !all.isEmpty && selection == all
    }

    private var selectionBar: some View {
        HStack(spacing: 10) {
            Text("已选 \(selection.count) 条")
                .font(.system(size: 11.5, weight: .medium))
            Spacer()
            Button(allSelected ? "取消全选" : "全选") {
                let all = Set(state.filesInScope.map(\.id))
                selection = allSelected ? [] : all
            }
            .controlSize(.small)
            Button("删除", role: .destructive) {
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

    private func deleteSelected() {
        let incoming = state.isIncomingScope
        for file in state.filesInScope where selection.contains(file.id) {
            try? state.library.remove(file, fromIncoming: incoming)
        }
        selection.removeAll()
        selecting = false
        state.selectedFileID = nil
    }

    private var columnHeader: some View {
        HStack(spacing: 8) {
            Text("名称").frame(maxWidth: .infinity, alignment: .leading)
            Text("大小").frame(width: 64, alignment: .trailing)
            Text("修改时间").frame(width: 84, alignment: .trailing)
            Text("状态").frame(width: 104, alignment: .trailing)
        }
        .font(.system(size: 11))
        .foregroundStyle(.tertiary)
        .padding(.horizontal, 16)
        .padding(.vertical, 5)
        .background(Color.primary.opacity(0.02))
        .overlay(alignment: .bottom) { Divider().opacity(0.5) }
    }

    // MARK: - 内容

    @ViewBuilder
    private var content: some View {
        if state.filesInScope.isEmpty, state.scope == .pool, state.selectedFolder == nil {
            emptyState
        } else {
            plainList(state.filesInScope, emptyTitle: emptyTitle)
        }
    }

    private func row(_ file: PoolFile, inspectAsIncoming: Bool = false) -> some View {
        PoolFileRow(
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

    private func plainList(_ files: [PoolFile], emptyTitle: String) -> some View {
        Group {
            if files.isEmpty {
                VStack(spacing: 9) {
                    Image(systemName: "folder")
                        .font(.system(size: 30, weight: .light))
                        .foregroundStyle(.quaternary)
                    Text(emptyTitle)
                        .font(.system(size: 14, weight: .semibold))
                    Text("把文件拖进来，或从 Finder 拷入。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    Button("在 Finder 中打开") { state.revealRoot() }
                        .controlSize(.regular)
                        .padding(.top, 2)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(files) { file in
                            PoolFileRow(
                                file: file,
                                url: state.isIncomingScope
                                    ? state.library.paths.acceptURL(forRelativePath: file.relativePath)
                                    : state.library.paths.url(forRelativePath: file.relativePath),
                                incoming: state.isIncomingScope,
                                selecting: selecting,
                                selected: selecting
                                    ? selection.contains(file.id)
                                    : state.selectedFileID == file.id,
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
                                }
                            )
                        }
                    }
                    .padding(.bottom, 12)
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 9) {
            Image(systemName: "folder")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(.quaternary)
            Text("池子是空的")
                .font(.system(size: 14, weight: .semibold))
            Text("把文件放进 Share，就能发给配过的设备；别的设备送来的会挂在它名字下面。")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
            Button("在 Finder 中打开") { state.revealRoot() }
                .controlSize(.regular)
                .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 文案

    private var scopeTitle: String {
        if state.scope.deviceID != nil { return PoolL("设备目录") }
        if state.isIncomingScope { return PoolL("LeoPool 接收区") }
        return PoolL("LeoPool 共享")
    }

    private var listTitle: String {
        if state.selectedFolder == PoolAppState.timedFolderKey { return PoolL("定时信箱") }
        if let folder = state.selectedFolder, folder.hasPrefix(PoolAppState.incomingPrefix) {
            let id = String(folder.dropFirst(PoolAppState.incomingPrefix.count))
            let device = state.library.remoteDevices.first(where: { $0.id == id })
            return PoolL("%@ 送来的", device?.displayName ?? PoolL("这台设备"))
        }
        if state.selectedFolder == PoolAppState.unassignedIncomingKey { return PoolL("来源不明") }
        if let deviceID = state.scope.deviceID {
            let device = state.library.remoteDevices.first(where: { $0.id == deviceID })
            return PoolL("%@ 发来的", device?.displayName ?? PoolL("这台设备"))
        }
        return PoolL("我的 Share")
    }

    private var localPathLine: String {
        // 定时信箱是池外目录，别把内部占位 key 漏到界面上。
        if state.selectedFolder == PoolAppState.timedFolderKey {
            return "~/LeoPool/\(PoolPaths.timedFolderName)/"
        }
        // 设备视角要落到具体目录上，否则多台设备看到的都是同一个 Accept/。
        if let deviceID = state.scope.deviceID {
            return "~/LeoPool/Accept/\(state.library.incomingFolderName(for: deviceID))/"
        }
        if state.isIncomingScope {
            return "~/LeoPool/Accept/"
        }
        return "~/LeoPool/Share/"
    }

    private var emptyTitle: String {
        if state.scope.deviceID != nil { return PoolL("这台设备还没发东西过来") }
        if state.isIncomingScope { return PoolL("还没有收到东西") }
        return PoolL("Share 里还没有东西")
    }
}

/// 一行文件。
struct PoolFileRow: View {
    var file: PoolFile
    /// 真文件位置：Share 里的走 Share 根，收下的走 Accept 根。
    var url: URL?
    /// 收进来的文件不参与「同步到几台」，状态列直接写「已收到」。
    var incoming: Bool = false
    var selecting: Bool = false
    var selected: Bool
    var onSelect: () -> Void

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 7) {
                HStack(spacing: 7) {
                    PoolFileThumbnail(
                        url: url,
                        fallbackIcon: file.systemImage,
                        fallbackColor: selected ? PoolTheme.accent : Color.secondary,
                        size: CGSize(width: 26, height: 18),
                        cornerRadius: 3
                    )
                    Text(file.name)
                        .font(.system(size: 12.5))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Text(PoolFormat.bytes(file.byteCount))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .frame(width: 64, alignment: .trailing)

                Text(PoolFormat.listTime(file.modifiedAt))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .frame(width: 84, alignment: .trailing)

                if incoming {
                    HStack(spacing: 4) {
                        Image(systemName: "tray.and.arrow.down.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(PoolTheme.positive)
                        Text("已收到")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .frame(width: 104, alignment: .trailing)
                } else {
                    PoolStatusCell(status: file.status)
                        .frame(width: 104, alignment: .trailing)
                }

                if selecting {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 15))
                        .foregroundStyle(selected ? PoolTheme.accent : Color.secondary.opacity(0.6))
                        .frame(width: 18)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: PoolTheme.rowHeight)
            .background(selected ? PoolTheme.selectionFill : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// 状态列：六种状态各有图标与颜色，且永远带文字。
struct PoolStatusCell: View {
    var status: PoolFileStatus

    var body: some View {
        HStack(spacing: 4) {
            switch status {
            case .transferring(let progress):
                ProgressView(value: progress)
                    .progressViewStyle(.linear)
                    .frame(width: 34)
                Text("传输中")
                    .font(.system(size: 11))
                    .foregroundStyle(PoolTheme.warning)
            case .synced(let count):
                Image(systemName: count <= 1 ? "internaldrive" : "checkmark.circle.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(count <= 1 ? AnyShapeStyle(.secondary) : AnyShapeStyle(PoolTheme.positive))
                Text(count <= 1 ? "仅本机" : "已同步")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            case .awaitingPickup:
                Image(systemName: "clock")
                    .font(.system(size: 10))
                    .foregroundStyle(PoolTheme.warning)
                Text("待取")
                    .font(.system(size: 11))
                    .foregroundStyle(PoolTheme.warning)
            case .localMissing:
                Image(systemName: "icloud.slash")
                    .font(.system(size: 10))
                    .foregroundStyle(PoolTheme.warning)
                Text("本机无")
                    .font(.system(size: 11))
                    .foregroundStyle(PoolTheme.warning)
            case .archived:
                Image(systemName: "archivebox")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                Text("已归档")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            case .conflict:
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(PoolTheme.warning)
                Text("冲突副本")
                    .font(.system(size: 11))
                    .foregroundStyle(PoolTheme.warning)
            }
        }
        .lineLimit(1)
    }
}
