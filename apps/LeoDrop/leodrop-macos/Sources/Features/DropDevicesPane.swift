import AppKit
import Network
import LeogotoDropKit
import SwiftUI

/// 设备页：卡片网格。只列别的设备——这台机器自己是仓库，不占位置。
struct DropDevicesPane: View {
    @EnvironmentObject private var state: DropAppState
    @State private var showRename = false
    @State private var nameDraft = ""

    @State private var pairingTarget: DropDevice?
    @State private var busyID: String?
    @State private var result = ""

    private func pair(_ device: DropDevice, using digits: String? = nil) {
        guard busyID == nil else { return }
        busyID = device.id
        result = ""
        Task {
            defer { busyID = nil }
            do {
                _ = try await state.sync.requestPairNearby(id: device.id, code: digits)
                result = device.displayName + " · " + DropL("配对成功")
            } catch {
                result = device.displayName + " · " + error.localizedDescription
            }
        }
    }

    @ViewBuilder private func pairButton(_ device: DropDevice) -> some View {
        if busyID == device.id {
            ProgressView().controlSize(.small)
        } else {
            Button {
                pairingTarget = device
            } label: {
                Text(DropL("配对"))
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 13).padding(.vertical, 6)
                    .foregroundStyle(DropTheme.accent)
                    .background(DropTheme.accent.opacity(0.12), in: Capsule())
            }
            .buttonStyle(.plain)
            .fixedSize()
            .disabled(busyID != nil)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                pairingCodeCard
                Text(DropL("已配对设备")).font(.headline)
                pairedList
                HStack {
                    Text(DropL("附近设备")).font(.headline)
                    Button { state.sync.rescanSubnet() } label: { Image(systemName: "arrow.clockwise") }
                        .accessibilityLabel(DropL("刷新"))
                }
                if state.sync.nearbyDevices.isEmpty && state.sync.discoveryError == nil {
                    HStack {
                        if state.sync.isScanning { ProgressView().controlSize(.small) }
                        Text(DropL("请在两台设备上打开 LeoDrop，并同时开启蓝牙和 Wi-Fi，或将两台设备连接到同一局域网。"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if let error = state.sync.discoveryError {
                    Text(error).font(.caption).foregroundStyle(.secondary)
                }
                if !result.isEmpty { Text(result).foregroundStyle(.secondary) }
                ForEach(state.sync.nearbyDevices) { device in
                    HStack(spacing: 9) {
                        DropDeviceBadgeView(deviceID: device.id, size: 22)
                        HStack(spacing: 4) {
                            DropKindMark(symbol: device.kind.systemImage)
                            Text(device.displayName)
                        }
                        Text(DropDeviceBadge.code(for: device.id))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                        Spacer()
                        addressField(device)
                        pairButton(device)
                    }.padding(12).background(DropTheme.surface, in: RoundedRectangle(cornerRadius: 10))
                }
            }
            .padding(18)
        }
        .task { state.sync.rescanSubnet() }
        .sheet(item: $pairingTarget) { device in
            NearbyPairSheet(device: device) { digits in
                pairingTarget = nil
                pair(device, using: digits)
            }
        }
        .alert(Text(DropL("修改本机名称")), isPresented: $showRename) {
            TextField(DropL("设备名称"), text: $nameDraft)
            Button(DropL("取消"), role: .cancel) {}
            Button(DropL("保存")) { state.renameLocalDevice(nameDraft) }
        } message: {
            Text(DropL("局域网里对外报的就是这个名字；iPhone 上按它给你建收件目录。"))
        }
    }

    /// 本机身份：本机 · 设备码 · 局域网地址和端口。不广播时也照样显示，状态靠前面那个点表示。
    private var localIdentityLine: String {
        var parts = [DropL("本机"), DropDeviceBadge.code(for: state.library.localDevice.id)]
        if let address = DropHostAddress.hostPort(state.sync.listeningPort) {
            parts.append(address)
        }
        return parts.joined(separator: " · ")
    }

    /// 已配对设备：横向一行一台，地址和收件数都在同一行里。
    @ViewBuilder
    private var pairedList: some View {
        let devices = state.library.prioritizedDevices
        if devices.isEmpty {
            Text(DropL("还没有配对的设备。手机点「输入配对码」，填上面的数字。"))
                .font(.system(size: 11.5))
                .foregroundStyle(.tertiary)
                .padding(.vertical, 8)
        } else {
            VStack(spacing: 0) {
                ForEach(devices) { device in
                    remoteRow(device)
                    if device.id != devices.last?.id {
                        Divider().opacity(0.4)
                    }
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(DropTheme.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(DropTheme.hairline, lineWidth: 1)
            )
        }
    }

    private func remoteRow(_ device: DropDevice) -> some View {
        HStack(spacing: 10) {
            DropDeviceBadgeView(deviceID: device.id, size: 20)
                .frame(width: 20)

            HStack(spacing: 5) {
                DropKindMark(symbol: device.kind.systemImage)
                Text(device.displayName)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Text(DropDeviceBadge.code(for: device.id))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            .frame(minWidth: 65, maxWidth: 210, alignment: .leading)

            HStack(spacing: 5) {
                DropDot(tone: device.isOnline ? .online : .offline, size: 6)
                Text(DropPresenceText(device))
                    .font(.system(size: 11))
                    .foregroundStyle(device.isOnline ? DropTheme.positive : Color.secondary)
                    .lineLimit(1)
            }
            .frame(width: 80, alignment: .leading)

            addressField(device)

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                if state.library.isIncomingFolderHidden(device.id) {
                    Button {
                        state.library.restoreIncomingFolder(for: device.id)
                        state.selectShareDevice(device.id)
                        state.open(.drop)
                    } label: {
                        Image(systemName: "eye")
                    }
                    .help(DropL("在侧栏显示"))
                    .accessibilityLabel(DropL("在侧栏显示"))
                }
                Button(DropL("重命名")) { state.beginRenameDevice(device) }
                Button(DropL("解除配对")) { state.sync.unpair(id: device.id) }
            }
            .controlSize(.small)
            .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    @ViewBuilder private func addressField(_ device: DropDevice) -> some View {
        if let host = device.lastKnownHost?.split(separator: "%").first.map(String.init),
           IPv4Address(host) != nil || IPv6Address(host)?.isLinkLocal == false {
            VStack(alignment: .leading, spacing: 0) {
                Text("IP").font(.system(size: 9.5)).foregroundStyle(.tertiary)
                Text(verbatim: host)
                    .font(.system(size: 11.5, design: .monospaced))
                    .lineLimit(1)
                    .textSelection(.enabled)
            }
            .frame(width: 115, alignment: .leading)
            .help(host)
            .contextMenu {
                Button(DropL("复制")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(host, forType: .string)
                }
            }
        }
    }

    /// 这台机器的全部信息 + 配对码，收在同一张卡里。
    private var pairingCodeCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 8) {
                // 徽标高度对齐右侧两行文字的总高，原来 20 显得偏小。
                DropDeviceBadgeView(deviceID: state.library.localDevice.id, size: 32)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        DropKindMark(symbol: "laptopcomputer")
                        Text(state.library.localDevice.name)
                            .font(.system(size: 13, weight: .semibold))
                        Button {
                            nameDraft = state.library.localDevice.name
                            showRename = true
                        } label: {
                            Image(systemName: "pencil")
                                .font(.system(size: 10))
                        }
                        .buttonStyle(.plain)
                        .help(DropL("修改本机名称"))

                        Text(state.folderAccess.acceptURL.path)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                    }

                    HStack(spacing: 5) {
                        DropDot(tone: state.sync.isBroadcasting ? .online : .offline, size: 5)
                        Text(localIdentityLine)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 8)
            }

            Divider().opacity(0.4)

            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(DropL("配对码")).font(.system(size: 10.5)).foregroundStyle(.tertiary)
                    Text(state.sync.pairingCode.isEmpty ? "—" : state.sync.pairingCode)
                        .font(.system(size: 22, weight: .semibold, design: .monospaced))
                        .textSelection(.enabled)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(DropL("选择附近设备发起配对，或在对方设备输入此码。"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Text(DropL("配对码每 24 小时更换，使用后立即失效。"))
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                    Text(DropL("没配对的人能看见这台机器，但推不进来。"))
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
                Spacer()
                Button(DropL("换一个")) { state.sync.rotatePairingCode() }
                    .controlSize(.small)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(DropTheme.accent.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(DropTheme.accent.opacity(0.2), lineWidth: 1)
        )
    }


}

/// 配对说明页。不做假的配对码：同一局域网内 Bonjour 自动发现。
struct DropPairingSheet: View {
    @EnvironmentObject private var state: DropAppState

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(DropL("添加设备"))
                .font(.system(size: 16, weight: .semibold))

            Text(DropL("这台机器的配对码：%@。在 iPhone 上点「输入配对码」填进去，配对完就在设备列表里。", state.sync.pairingCode))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 6) {
                Text(DropL("前提")).font(.system(size: 11)).foregroundStyle(.tertiary)
                bullet("双端都开机，App 在运行")
                bullet("请在两台设备上打开 LeoDrop，并同时开启蓝牙和 Wi-Fi，或将两台设备连接到同一局域网。")
                bullet("iPhone 端保持前台：iOS 不能后台常驻，同步只在它在前台或你点的那一刻发生")
            }

            Divider()

            Text(DropL("现在看得到的设备")).font(.system(size: 11)).foregroundStyle(.tertiary)

            if state.library.prioritizedDevices.isEmpty {
                HStack(spacing: 6) {
                    DropDot(tone: .offline, size: 6)
                    Text(DropL("还没有设备出现。本机正在广播：%@", state.sync.isBroadcasting ? DropL("是") : DropL("否")))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
            } else {
                ForEach(state.library.prioritizedDevices) { device in
                    HStack(spacing: 6) {
                        Image(systemName: device.kind.systemImage)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .frame(width: 14)
                        Text(device.displayName).font(.system(size: 12))
                        Text(device.rootPath)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.tertiary)
                        Spacer()
                        DropTag(text: DropPresenceText(device), tone: device.isOnline ? .online : .offline)
                    }
                }
            }

            HStack {
                Spacer()
                Button(DropL("完成")) { state.showingPairing = false }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 460)
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text("·").foregroundStyle(.tertiary)
            Text(DropL(text))
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct NearbyPairSheet: View {
    let device: DropDevice
    let pair: (String?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var enteringCode = false
    @State private var digits = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 18) {
            HStack {
                if enteringCode {
                    Button {
                        enteringCode = false
                        digits = ""
                    } label: { Image(systemName: "chevron.left") }
                    .accessibilityLabel(DropL("返回"))
                }
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 18))
                }
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel(DropL("取消"))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)

            Image(systemName: device.kind.systemImage)
                .font(.system(size: 26, weight: .medium))
                .foregroundStyle(DropTheme.accent)
                .frame(width: 56, height: 56)
                .background(DropTheme.accent.opacity(0.12), in: Circle())
            Text(device.displayName)
                .font(.title2.bold()).lineLimit(2).multilineTextAlignment(.center)
            if enteringCode {
                Text(DropL("在对方的配对页面查看配对码。"))
                    .foregroundStyle(.secondary).multilineTextAlignment(.center)
                TextField(DropL("配对码"), text: $digits)
                    .textFieldStyle(.plain)
                    .font(.system(size: 22, weight: .medium, design: .monospaced))
                    .multilineTextAlignment(.center)
                    .padding(12)
                    .background(DropTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 10))
                    .focused($focused)
                    .onAppear { focused = true }
                    .onChange(of: digits) { value in
                        digits = String(value.filter { $0.isASCII && $0.isNumber }.prefix(6))
                    }
                Button(DropL("配对")) { pair(digits) }
                    .buttonStyle(.borderedProminent).tint(DropTheme.accent)
                    .controlSize(.large).keyboardShortcut(.defaultAction)
                    .disabled(digits.count != 6)
            } else {
                VStack(spacing: 10) {
                    option("请求对方确认", icon: "person.crop.circle.badge.checkmark") { pair(nil) }
                    option("输入配对码", icon: "number.square") { enteringCode = true }
                }
            }
        }
        .padding(22)
        .frame(width: 360)
        .background(DropTheme.canvas)
    }

    private func option(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 17))
                    .foregroundStyle(DropTheme.accent).frame(width: 24)
                Text(DropL(title)).font(.body.weight(.medium))
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            }
            .padding(15)
            .background(DropTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
