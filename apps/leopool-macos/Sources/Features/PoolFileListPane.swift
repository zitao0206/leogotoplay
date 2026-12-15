import LeogotoPoolKit
import SwiftUI

/// 文件列表。
///
/// 池子页从上往下是：**我的 Share**（能发出去的），然后一台设备一摞（它送来的）。
/// 收件不在一个笼统的「收进来的」里，跟着设备走——"这是谁给的"比"这是收的"更有用。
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
                content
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
            Text("上的目录")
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

    // MARK: - 内容

    @ViewBuilder
    private var content: some View {
        if isGroupedView {
            groupedContent
        } else {
            plainList(state.filesInScope, emptyTitle: emptyTitle)
        }
    }

    /// 只有「我的 Share」这一层是分组的；点进某一摞就只看那一摞。
    private var isGroupedView: Bool {
        state.scope == .pool && state.selectedFolder == nil
    }

    private var groupedContent: some View {
        let shareFiles = state.library.files
        let devices = state.library.remoteDevices.filter { !$0.isLocal }
        let anything = !shareFiles.isEmpty || !state.library.incoming.isEmpty
        return Group {
            if !anything {
                emptyState
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        sectionHeader(
                            icon: "paperplane.fill",
                            title: "我的 Share",
                            subtitle: "这台机器能发出去的",
                            count: shareFiles.count,
                            tone: PoolTheme.accent
                        )
                        if shareFiles.isEmpty {
                            sectionEmpty("Share 还是空的。把文件拖进来，别的设备就能取。")
                        } else {
                            ForEach(shareFiles) { file in
                                row(file)
                            }
                        }

                        ForEach(devices) { device in
                            let files = state.library.incomingFiles(from: device.id)
                            sectionHeader(
                                icon: device.kind.systemImage,
                                title: device.name,
                                subtitle: device.isOnline
                                    ? "在线 · 它送来的"
                                    : "\(device.presenceText()) · 它送来的",
                                count: files.count,
                                tone: device.isOnline ? PoolTheme.positive : Color.secondary
                            )
                            if files.isEmpty {
                                sectionEmpty("还没有从这台设备收到东西。")
                            } else {
                                ForEach(files) { file in
                                    row(file, inspectAsIncoming: true)
                                }
                            }
                        }

                        if !state.library.unassignedIncoming.isEmpty {
                            sectionHeader(
                                icon: "questionmark.folder",
                                title: "来源不明",
                                subtitle: "升级之前收下的，没记发送方",
                                count: state.library.unassignedIncoming.count,
                                tone: Color.secondary
                            )
                            ForEach(state.library.unassignedIncoming) { file in
                                row(file, inspectAsIncoming: true)
                            }
                        }
                    }
                    .padding(.bottom, 14)
                }
            }
        }
    }

    private func sectionHeader(
        icon: String,
        title: String,
        subtitle: String,
        count: Int,
        tone: Color
    ) -> some View {
        HStack(spacing: 7) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tone)
            Text(title)
                .font(.system(size: 12, weight: .semibold))
            Text("· \(count)")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            Text(subtitle)
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 5)
        .contentShape(Rectangle())
    }

    private func sectionEmpty(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11.5))
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
    }

    private func row(_ file: PoolFile, inspectAsIncoming: Bool = false) -> some View {
        PoolFileRow(
            file: file,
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
                                incoming: state.isIncomingScope,
                                selected: state.selectedFileID == file.id,
                                onSelect: {
                                    state.selectedFileID = file.id
                                    state.selectingIncoming = state.isIncomingScope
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
        if let deviceID = state.scope.deviceID {
            return state.library.remoteDevices.first(where: { $0.id == deviceID })?.name ?? "设备"
        }
        if state.isIncomingScope { return "LeoPool 接收区" }
        return "LeoPool 共享"
    }

    private var listTitle: String {
        if state.selectedFolder == PoolAppState.timedFolderKey { return "定时信箱" }
        if let folder = state.selectedFolder, folder.hasPrefix(PoolAppState.incomingPrefix) {
            let id = String(folder.dropFirst(PoolAppState.incomingPrefix.count))
            let device = state.library.remoteDevices.first(where: { $0.id == id })
            return "\(device?.name ?? "这台设备") 送来的"
        }
        if state.selectedFolder == PoolAppState.unassignedIncomingKey { return "来源不明" }
        return "池子"
    }

    private var localPathLine: String {
        // 定时信箱是池外目录，别把内部占位 key 漏到界面上。
        if state.selectedFolder == PoolAppState.timedFolderKey {
            return "~/LeoPool/\(PoolPaths.timedFolderName)/"
        }
        if state.isIncomingScope {
            return "~/LeoPool/Accept/"
        }
        if let deviceID = state.scope.deviceID,
           let device = state.library.remoteDevices.first(where: { $0.id == deviceID }) {
            return device.rootPath
        }
        return "~/LeoPool/Share/"
    }

    private var emptyTitle: String {
        if state.isIncomingScope { return "还没有收到东西" }
        return "Share 里还没有东西"
    }
}

/// 一行文件。
struct PoolFileRow: View {
    var file: PoolFile
    /// 收进来的文件不参与「同步到几台」，状态列直接写「已收到」。
    var incoming: Bool = false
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

                if incoming {
                    HStack(spacing: 4) {
                        Image(systemName: "tray.and.arrow.down.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(PoolTheme.positive)
                        Text("已收到")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .frame(width: 132, alignment: .trailing)
                } else {
                    PoolStatusCell(status: file.status)
                        .frame(width: 132, alignment: .trailing)
                }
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
