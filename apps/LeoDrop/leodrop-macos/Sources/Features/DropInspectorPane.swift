import LeogotoDropKit
import SwiftUI

/// 第三栏：280pt 检查器。
///
/// 只列能真实推导出来的信息（路径、来源、持有设备），不编造活动记录。
struct DropInspectorPane: View {
    @EnvironmentObject private var state: DropAppState

    var body: some View {
        Group {
            if let file = state.selectedFile {
                detail(file)
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "sidebar.right")
                        .font(.system(size: 26, weight: .light))
                        .foregroundStyle(.quaternary)
                    Text(DropL("未选择文件"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: DropTheme.inspectorWidth)
        .background(DropTheme.inspectorBackground)
    }

    private func detail(_ file: DropFile) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Image(systemName: file.systemImage)
                    .font(.system(size: 30, weight: .light))
                    .foregroundStyle(DropTheme.accent)
                    .padding(.bottom, 8)

                Text(file.name)
                    .font(.system(size: 13.5, weight: .semibold))
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)

                Text("\(DropFormat.bytes(file.byteCount)) · \(DropFormat.listTime(file.modifiedAt))")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .padding(.top, 2)

                Divider().padding(.vertical, 12)

                keyValue("逻辑路径", value: DropFormat.path(file.relativePath))
                keyValue("本机路径", value: localPath(for: file))
                keyValue("来源", value: sourceName(for: file))
                keyValue("状态", value: state.isIncomingScope ? DropL("已收到") : DropStatusLabel(file.status))

                Divider().padding(.vertical, 12)

                if let sender = incomingSender(for: file) {
                    Text(DropL("谁发来的"))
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
                        DropDot(tone: sender.isOnline ? .online : .offline, size: 6)
                    }
                    .padding(.vertical, 3)
                } else if state.isIncomingScope {
                    Text(DropL("谁发来的"))
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .padding(.bottom, 6)
                    Text(DropL("升级前收下的，没记发送方。"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                } else {
                    Text(DropL("谁手上有这一份"))
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .padding(.bottom, 6)

                    let holders = state.library.holders(of: file.relativePath)
                    if holders.isEmpty {
                        Text(DropL("这台设备上没有，其他设备也没声明持有。"))
                            .font(.system(size: 11.5))
                            .foregroundStyle(DropTheme.warning)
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
                                DropDot(tone: device.isOnline ? .online : .offline, size: 6)
                            }
                            .padding(.vertical, 3)
                        }
                    }
                }

                readOnlyNote

                Divider().padding(.vertical, 12)

                VStack(alignment: .leading, spacing: 6) {
                    // 两端都只留两件事：跳去 Finder 选中它，或者整文件删掉。
                    Button {
                        state.reveal(file)
                    } label: {
                        Label(DropL("在 Finder 中显示"), systemImage: "folder")
                            .frame(maxWidth: .infinity)
                    }

                    Button(role: .destructive) {
                        state.deleteConfirming(file)
                    } label: {
                        Label(DropL("删除"), systemImage: "trash")
                            .frame(maxWidth: .infinity)
                    }

                    if let conflict = conflictNote(for: file) {
                        Text(DropL(conflict))
                            .font(.system(size: 11))
                            .foregroundStyle(DropTheme.warning)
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
            Text(DropL("池内文件是只读快照：不能打开编辑，只能整文件删除或移出。这样同步永远不需要内容变更检测。"))
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 12)
    }

    private func keyValue(_ key: String, value: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(DropL(key))
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .frame(width: 62, alignment: .leading)
            Text(DropL(value))
                .font(.system(size: 11.5, design: .monospaced))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.bottom, 7)
    }

    private func localPath(for file: DropFile) -> String {
        // 收件区的文件落在 Accept，池子本体在 Share，两边的真实路径不能混。
        let root = state.isIncomingScope ? state.folderAccess.acceptURL : state.folderAccess.shareURL
        return root.appendingPathComponent(file.relativePath).path
    }

    private func sourceName(for file: DropFile) -> String {
        if let sender = incomingSender(for: file) {
            return sender.displayName
        }
        if state.isIncomingScope { return DropL("来源不明") }
        return state.library.localDevice.name
    }

    /// 收件行对应的发送方：要么当前正停在某台设备，要么按目录里的记录反查。
    private func incomingSender(for file: DropFile) -> DropDevice? {
        guard state.isIncomingScope else { return nil }
        let devices = state.library.remoteDevices
        if let deviceID = state.scope.deviceID {
            return devices.first(where: { $0.id == deviceID })
        }
        guard let senderID = file.originDeviceID else { return nil }
        return devices.first(where: { $0.id == senderID })
    }

    private func conflictNote(for file: DropFile) -> String? {
        if case .conflict = file.status {
            return DropL("同名但内容不同。两份都留着，谁也没覆盖谁。")
        }
        return nil
    }
}
