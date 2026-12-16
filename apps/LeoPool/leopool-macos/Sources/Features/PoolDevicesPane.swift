import LeogotoPoolKit
import SwiftUI

/// 设备页：卡片网格。只列别的设备——这台机器自己是仓库，不占位置。
struct PoolDevicesPane: View {
    @EnvironmentObject private var state: PoolAppState
    @State private var showRename = false
    @State private var nameDraft = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                pairingCodeCard
                localStatusBar
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 12)], spacing: 12) {
                    ForEach(state.library.prioritizedDevices) { device in
                        remoteCard(device)
                    }
                    addCard
                }
                nearbySection
            }
            .padding(18)
        }
        .alert("修改本机名称", isPresented: $showRename) {
            TextField("设备名称", text: $nameDraft)
            Button("取消", role: .cancel) {}
            Button("保存") { state.renameLocalDevice(nameDraft) }
        } message: {
            Text("局域网里对外报的就是这个名字；iPhone 上按它给你建收件目录。")
        }
        .sheet(isPresented: $state.showingPairing) {
            PoolPairingSheet()
                .environmentObject(state)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("设备").font(.system(size: 11)).foregroundStyle(.secondary)
            Text("\(state.library.prioritizedDevices.count) 台设备")
                .font(.system(size: 19, weight: .semibold))
            Text("这里只列别的设备。这台机器自己是仓库，东西落进 ~/LeoPool/Accept。")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
        }
    }

    /// 自己是哪台、广播在哪个地址，压成一行就够了，不必占一张设备卡。
    private var localStatusBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "laptopcomputer")
                .font(.system(size: 11))
                .foregroundStyle(PoolTheme.accent)
            Text(state.library.localDevice.name)
                .font(.system(size: 11.5, weight: .medium))
            Button {
                nameDraft = state.library.localDevice.name
                showRename = true
            } label: {
                Image(systemName: "pencil")
                    .font(.system(size: 10))
            }
            .buttonStyle(.plain)
            .help("修改本机名称")
            Text("这台机器 · 共享 ~/LeoPool/Share")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
            Text(broadcastNote)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Button("在 Finder 中显示") { state.revealRoot() }
                .controlSize(.small)
        }
        .padding(.horizontal, 2)
    }

    /// 把地址和端口写出来，iPhone 发现不到时可以手输。
    private var broadcastNote: String {
        guard state.sync.isBroadcasting else {
            return "没有广播：其他设备看不到这台机器"
        }
        guard let address = PoolHostAddress.hostPort(state.sync.listeningPort) else {
            return "正在广播 · 端口 \(state.sync.listeningPort.map(String.init) ?? "—")"
        }
        return "正在广播 · \(address)"
    }

    private func remoteCard(_ device: PoolDevice) -> some View {
        let received = state.library.incomingFiles(from: device.id).count

        // 「收过几个」已经在中间那行写着，note 里不再重复一遍。
        let noteParts: [String] = [device.presenceText()]

        return card(
            name: device.displayName,
            kind: device.kind,
            presence: device.presenceText(),
            online: device.isOnline,
            path: device.rootPath,
            consistency: received == 0 ? "还没收到东西" : "收过 \(received) 个",
            consistencyWarning: false,
            note: noteParts.joined(separator: " · "),
            pinned: device.isPinned,
            trailingButtons: [
                (device.isPinned ? "取消置顶" : "置顶", { state.library.togglePinned(id: device.id) }),
                ("同步", { state.syncNow() }),
                ("重命名", { state.beginRenameDevice(device) }),
                ("解除配对", { state.library.unpair(id: device.id) })
            ]
        )
    }

    /// 配对码：别人看见这台机器不算数，得有这串数字才能进来。
    private var pairingCodeCard: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text("配对码").font(.system(size: 10.5)).foregroundStyle(.tertiary)
                Text(state.sync.pairingCode.isEmpty ? "—" : state.sync.pairingCode)
                    .font(.system(size: 22, weight: .semibold, design: .monospaced))
                    .textSelection(.enabled)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("在 iPhone 上点「输入配对码」，把这串填进去。七天一换，也能手动换。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Text("还剩 \(state.sync.pairingCodeDaysLeft) 天自动换")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                Text("没配对的人能看见这台机器，但推不进来。")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
            Spacer()
            Button("换一个") { state.sync.rotatePairingCode() }
                .controlSize(.small)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(PoolTheme.accent.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(PoolTheme.accent.opacity(0.2), lineWidth: 1)
        )
    }

    /// 扫描/发现到的局域网设备全列出来，含已经配对连上的；
    /// 已连接的标绿，没配对的直接给配对按钮。
    @ViewBuilder
    private var nearbySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("局域网里的设备")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                if state.sync.isScanning {
                    Text("扫描中…").font(.system(size: 10.5)).foregroundStyle(PoolTheme.accent)
                }
                Spacer()
            }
            if state.sync.lanDevices.isEmpty {
                Text("还没有扫到别的设备。双端都开机、连同一个 Wi-Fi 就会出现在这里。")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            } else {
                VStack(spacing: 0) {
                    ForEach(state.sync.lanDevices) { device in
                        lanRow(device)
                        if device.id != state.sync.lanDevices.last?.id {
                            Divider().opacity(0.4)
                        }
                    }
                }
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.03))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(PoolTheme.hairline, lineWidth: 1)
                )
            }
        }
        .padding(.top, 4)
    }

    private func lanRow(_ device: PoolDevice) -> some View {
        let connected = state.library.isPaired(device.id)
        return HStack(spacing: 8) {
            Image(systemName: device.kind.systemImage)
                .font(.system(size: 12))
                .foregroundStyle(connected ? PoolTheme.positive : Color.secondary)
                .frame(width: 16)
            Text(device.displayName)
                .font(.system(size: 12.5, weight: connected ? .medium : .regular))
                .lineLimit(1)
            if let host = device.lastKnownHost {
                Text(host)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }
            Spacer(minLength: 8)
            if connected {
                HStack(spacing: 4) {
                    PoolDot(tone: .online, size: 6)
                    Text("已连接")
                        .font(.system(size: 11))
                        .foregroundStyle(PoolTheme.positive)
                }
            } else {
                Button("配对") { state.sync.pairNearby(id: device.id) }
                    .controlSize(.small)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    private var addCard: some View {
        Button {
            state.showingPairing = true
        } label: {
            VStack(spacing: 6) {
                Image(systemName: "plus.circle")
                    .font(.system(size: 22, weight: .light))
                Text("添加设备")
                    .font(.system(size: 12))
            }
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 132)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.secondary.opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            )
        }
        .buttonStyle(.plain)
    }

    private func card(
        name: String,
        kind: PoolDevice.Kind,
        presence: String,
        online: Bool,
        path: String,
        consistency: String,
        consistencyWarning: Bool,
        note: String,
        pinned: Bool = false,
        trailingButtons: [(String, () -> Void)]
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: kind.systemImage)
                    .font(.system(size: 13))
                    .foregroundStyle(PoolTheme.accent)
                Text(name)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                if pinned { PoolPinBadge() }
                Spacer()
                HStack(spacing: 4) {
                    PoolDot(tone: online ? .online : .offline, size: 6)
                    PoolTag(text: presence, tone: online ? .online : .offline)
                }
            }

            HStack(spacing: 6) {
                Text("它的路径")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                Text(path)
                    .font(.system(size: 11, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
            }

            HStack(spacing: 6) {
                Text("目录")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                Text(consistency)
                    .font(.system(size: 11))
                    .foregroundStyle(consistencyWarning ? PoolTheme.warning : PoolTheme.positive)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }

            Text(note)
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 6) {
                ForEach(Array(trailingButtons.enumerated()), id: \.offset) { _, item in
                    Button(item.0, action: item.1)
                        .controlSize(.small)
                }
                Spacer()
            }
            .padding(.top, 2)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.035))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(PoolTheme.hairline, lineWidth: 1)
        )
    }
}

/// 配对说明页。不做假的配对码：同一局域网内 Bonjour 自动发现。
struct PoolPairingSheet: View {
    @EnvironmentObject private var state: PoolAppState

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("添加设备")
                .font(.system(size: 16, weight: .semibold))

            Text("这台机器的配对码：\(state.sync.pairingCode)。在 iPhone 上点「输入配对码」填进去，配对完就在设备列表里。")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 6) {
                Text("前提").font(.system(size: 11)).foregroundStyle(.tertiary)
                bullet("双端都开机，App 在运行")
                bullet("接在同一个 Wi-Fi（不同网段要打开「允许跨网段直连」）")
                bullet("iPhone 端保持前台：iOS 不能后台常驻，同步只在它在前台或你点的那一刻发生")
            }

            Divider()

            Text("现在看得到的设备").font(.system(size: 11)).foregroundStyle(.tertiary)

            if state.library.prioritizedDevices.isEmpty {
                HStack(spacing: 6) {
                    PoolDot(tone: .offline, size: 6)
                    Text("还没有设备出现。本机正在广播：\(state.sync.isBroadcasting ? "是" : "否")")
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
                        PoolTag(text: device.presenceText(), tone: device.isOnline ? .online : .offline)
                    }
                }
            }

            HStack {
                Spacer()
                Button("完成") { state.showingPairing = false }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 460)
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text("·").foregroundStyle(.tertiary)
            Text(text)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
