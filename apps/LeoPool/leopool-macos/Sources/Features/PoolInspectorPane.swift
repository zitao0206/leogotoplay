import LeogotoPoolKit
import SwiftUI

/// 第三栏：280pt 检查器。
///
/// 只列能真实推导出来的信息（路径、来源、持有设备），不编造活动记录。
struct PoolInspectorPane: View {
    @EnvironmentObject private var state: PoolAppState

    var body: some View {
        Group {
            if let file = state.selectedFile {
                detail(file)
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "sidebar.right")
                        .font(.system(size: 26, weight: .light))
                        .foregroundStyle(.quaternary)
                    Text("未选择文件")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: PoolTheme.inspectorWidth)
        .background(PoolTheme.inspectorBackground)
    }

    private func detail(_ file: PoolFile) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Image(systemName: file.systemImage)
                    .font(.system(size: 30, weight: .light))
                    .foregroundStyle(PoolTheme.accent)
                    .padding(.bottom, 8)

                Text(file.name)
                    .font(.system(size: 13.5, weight: .semibold))
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)

                Text("\(PoolFormat.bytes(file.byteCount)) · \(PoolFormat.listTime(file.modifiedAt))")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .padding(.top, 2)

                Divider().padding(.vertical, 12)

                keyValue("逻辑路径", value: PoolFormat.path(file.relativePath))
                keyValue("本机路径", value: localPath(for: file))
                keyValue("来源", value: sourceName(for: file))
                keyValue("状态", value: state.isIncomingScope ? "已收到" : file.status.label)

                Divider().padding(.vertical, 12)

                if let sender = incomingSender(for: file) {
                    Text("谁发来的")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .padding(.bottom, 6)
                    HStack(spacing: 6) {
                        Image(systemName: sender.kind.systemImage)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .frame(width: 14)
                        Text(sender.displayName)
                            .font(.system(size: 11.5))
                        Spacer()
                        PoolDot(tone: sender.isOnline ? .online : .offline, size: 6)
                    }
                    .padding(.vertical, 3)
                } else if state.isIncomingScope {
                    Text("谁发来的")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .padding(.bottom, 6)
                    Text("升级前收下的，没记发送方。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                } else {
                    Text("谁手上有这一份")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .padding(.bottom, 6)

                    let holders = state.library.holders(of: file.relativePath)
                    if holders.isEmpty {
                        Text("这台设备上没有，其他设备也没声明持有。")
                            .font(.system(size: 11.5))
                            .foregroundStyle(PoolTheme.warning)
                    } else {
                        ForEach(holders) { device in
                            HStack(spacing: 6) {
                                Image(systemName: device.kind.systemImage)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 14)
                                Text(device.displayName)
                                    .font(.system(size: 11.5))
                                Spacer()
                                PoolDot(tone: device.isOnline ? .online : .offline, size: 6)
                            }
                            .padding(.vertical, 3)
                        }
                    }
                }

                readOnlyNote

                Divider().padding(.vertical, 12)

                VStack(alignment: .leading, spacing: 6) {
                    if state.isIncomingScope || file.originDeviceID == nil {
                        Button {
                            state.reveal(file)
                        } label: {
                            Label("在 Finder 中显示", systemImage: "folder")
                                .frame(maxWidth: .infinity)
                        }
                    } else {
                        Button {
                            state.syncNow()
                        } label: {
                            Label("取回这一份", systemImage: "arrow.down.circle")
                                .frame(maxWidth: .infinity)
                        }
                        .disabled(state.sync.onlinePeerCount == 0)
                    }

                    if state.isIncomingScope {
                        Button(role: .destructive) {
                            state.deleteConfirmingPickup(file)
                        } label: {
                            Label("删除", systemImage: "trash")
                                .frame(maxWidth: .infinity)
                        }
                    } else if file.originDeviceID == nil {
                        Button {
                            state.moveOut(file)
                        } label: {
                            Label("移出池子…", systemImage: "arrow.up.right.square")
                                .frame(maxWidth: .infinity)
                        }
                        Button(role: .destructive) {
                            state.deleteConfirmingPickup(file)
                        } label: {
                            Label("删除", systemImage: "trash")
                                .frame(maxWidth: .infinity)
                        }
                    }

                    if let conflict = conflictNote(for: file) {
                        Text(conflict)
                            .font(.system(size: 11))
                            .foregroundStyle(PoolTheme.warning)
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var readOnlyNote: some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "lock.doc")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
                .padding(.top, 1)
            Text("池内文件是只读快照：不能打开编辑，只能整文件删除或移出。这样同步永远不需要内容变更检测。")
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 12)
    }

    private func keyValue(_ key: String, value: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(key)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .frame(width: 62, alignment: .leading)
            Text(value)
                .font(.system(size: 11.5, design: .monospaced))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.bottom, 7)
    }

    private func localPath(for file: PoolFile) -> String {
        // 收件区的文件落在 Accept，池子本体在 Share，两边的真实路径不能混。
        if state.isIncomingScope {
            return "~/LeoPool/Accept/\(file.relativePath)"
        }
        return "~/LeoPool/Share/\(file.relativePath)"
    }

    private func sourceName(for file: PoolFile) -> String {
        if let sender = incomingSender(for: file) {
            return sender.displayName
        }
        if state.isIncomingScope { return "来源不明" }
        return state.library.localDevice.name
    }

    /// 收件行对应的发送方：要么当前正停在某台设备，要么按目录里的记录反查。
    private func incomingSender(for file: PoolFile) -> PoolDevice? {
        guard state.isIncomingScope else { return nil }
        let devices = state.library.remoteDevices
        if let deviceID = state.scope.deviceID {
            return devices.first(where: { $0.id == deviceID })
        }
        guard let senderID = file.originDeviceID else { return nil }
        return devices.first(where: { $0.id == senderID })
    }

    private func conflictNote(for file: PoolFile) -> String? {
        if case .conflict = file.status {
            return "同名但内容不同。两份都留着，谁也没覆盖谁。"
        }
        return nil
    }
}
