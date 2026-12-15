import LeogotoPoolKit
import SwiftUI

/// 文件列表。顶部并列逻辑路径与本机路径，这是池子的核心表达：
/// 同一个相对路径，在每台设备上落在不同的绝对位置。
struct PoolFileListPane: View {
    @EnvironmentObject private var state: PoolAppState

    var body: some View {
        VStack(spacing: 0) {
            header
            if state.selectedFolder == PoolAppState.timedFolderKey {
                PoolTimedList()
            } else {
                if let deviceID = state.scope.deviceID {
                    deviceScopeBar(deviceID: deviceID)
                }
                columnHeader
                rows
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // 最后一条定时投递揭示完，这一栏就没内容了，退回池子更合理。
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
                if let folder = state.selectedFolder,
                   folder != PoolAppState.timedFolderKey,
                   folder != PoolAppState.incomingFolderKey {
                    Text("›").font(.system(size: 11)).foregroundStyle(.tertiary)
                    Text(folder).font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }

            Text(listTitle)
                .font(.system(size: 19, weight: .semibold))

            HStack(spacing: 6) {
                Text(localPathLine)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if state.scope.deviceID != nil {
                    Text("· 该设备上的副本")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 8)
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 6) {
                Button {
                    state.revealRoot()
                } label: {
                    Label("在 Finder 中显示", systemImage: "folder")
                }
                .controlSize(.small)

                Button {
                    state.importViaPanel()
                } label: {
                    Label("添加", systemImage: "plus")
                }
                .controlSize(.small)
            }
            .padding(.trailing, 14)
            .padding(.top, 14)
        }
    }

    private func deviceScopeBar(deviceID: String) -> some View {
        let device = state.library.remoteDevices.first(where: { $0.id == deviceID })
        return HStack(spacing: 7) {
            Image(systemName: "wifi")
                .font(.system(size: 11))
                .foregroundStyle(PoolTheme.warning)
            Text("正在看")
                .font(.system(size: 11.5))
            Text(device?.name ?? "该设备")
                .font(.system(size: 11.5, weight: .semibold))
            Text(device?.rootPath ?? "/LeoPool/Share")
                .font(.system(size: 11.5, design: .monospaced))
            Text("上的目录，与池子共用同一套相对路径")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            Spacer()
            Button("回到池子") { state.backToPool() }
                .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(PoolTheme.warning.opacity(0.10))
        .overlay(alignment: .top) { Divider().opacity(0.4) }
        .overlay(alignment: .bottom) { Divider().opacity(0.4) }
    }

    private var columnHeader: some View {
        HStack(spacing: 8) {
            Text("名称").frame(maxWidth: .infinity, alignment: .leading)
            Text("大小").frame(width: 74, alignment: .trailing)
            Text("修改时间").frame(width: 96, alignment: .trailing)
            Text("状态").frame(width: 132, alignment: .trailing)
        }
        .font(.system(size: 11))
        .foregroundStyle(.tertiary)
        .padding(.horizontal, 16)
        .padding(.vertical, 5)
        .background(Color.primary.opacity(0.02))
        .overlay(alignment: .bottom) { Divider().opacity(0.5) }
    }

    // MARK: - 行

    private var rows: some View {
        let files = state.filesInScope
        return Group {
            if files.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(files) { file in
                            PoolFileRow(
                                file: file,
                                showFolderTag: state.selectedFolder == nil,
                                selected: state.selectedFileID == file.id,
                                onSelect: { state.selectedFileID = file.id }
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
            Text(emptyTitle)
                .font(.system(size: 14, weight: .semibold))
            Text("把文件拖进来，或从 Finder 拷入。其他设备上的同名目录会自动出现它们。")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
            Button("在 Finder 中打开") { state.revealRoot() }
                .controlSize(.regular)
                .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 文案

    private var scopeTitle: String {
        if let deviceID = state.scope.deviceID {
            return state.library.remoteDevices.first(where: { $0.id == deviceID })?.name ?? "设备"
        }
        if state.selectedFolder == PoolAppState.incomingFolderKey { return "LeoPool 接收区" }
        return "LeoPool 共享"
    }

    private var listTitle: String {
        if state.selectedFolder == PoolAppState.timedFolderKey { return "定时信箱" }
        if state.selectedFolder == PoolAppState.incomingFolderKey { return "收进来的" }
        return state.selectedFolder ?? "全部文件"
    }

    private var localPathLine: String {
        // 定时信箱是池外目录，别把内部占位 key 漏到界面上。
        if state.selectedFolder == PoolAppState.timedFolderKey {
            return "~/LeoPool/\(PoolPaths.timedFolderName)/"
        }
        if state.selectedFolder == PoolAppState.incomingFolderKey {
            return "~/LeoPool/Accept/"
        }
        if let deviceID = state.scope.deviceID,
           let device = state.library.remoteDevices.first(where: { $0.id == deviceID }) {
            let base = device.rootPath
            if let folder = state.selectedFolder { return "\(base)/\(folder)/" }
            return base
        }
        let base = "~/LeoPool/Share"
        if let folder = state.selectedFolder { return "\(base)/\(folder)/" }
        return base
    }

    private var emptyTitle: String {
        if state.selectedFolder == PoolAppState.incomingFolderKey { return "还没有收到东西" }
        if let folder = state.selectedFolder { return "\(folder) 里还没有东西" }
        return "池子是空的"
    }
}

/// 一行文件。
struct PoolFileRow: View {
    var file: PoolFile
    var showFolderTag: Bool
    var selected: Bool
    var onSelect: () -> Void

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 8) {
                HStack(spacing: 7) {
                    Image(systemName: file.systemImage)
                        .font(.system(size: 13))
                        .foregroundStyle(selected ? PoolTheme.accent : Color.secondary)
                        .frame(width: 16)
                    Text(file.name)
                        .font(.system(size: 12.5))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if showFolderTag {
                        Text(file.subdirectory)
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(
                                RoundedRectangle(cornerRadius: 3).fill(Color.secondary.opacity(0.10))
                            )
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Text(PoolFormat.bytes(file.byteCount))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .frame(width: 74, alignment: .trailing)

                Text(PoolFormat.listTime(file.modifiedAt))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .frame(width: 96, alignment: .trailing)

                PoolStatusCell(status: file.status)
                    .frame(width: 132, alignment: .trailing)
            }
            .padding(.horizontal, 16)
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
