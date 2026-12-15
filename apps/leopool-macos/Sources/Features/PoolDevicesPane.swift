import LeogotoPoolKit
import SwiftUI

/// 设备页：卡片网格。在线状态、本机路径、目录一致数都要写清楚。
struct PoolDevicesPane: View {
    @EnvironmentObject private var state: PoolAppState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 12)], spacing: 12) {
                    localCard
                    ForEach(state.library.remoteDevices.filter { !$0.isLocal }) { device in
                        remoteCard(device)
                    }
                    addCard
                }
            }
            .padding(18)
        }
        .sheet(isPresented: $state.showingPairing) {
            PoolPairingSheet()
                .environmentObject(state)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("设备").font(.system(size: 11)).foregroundStyle(.secondary)
            Text("\(state.library.remoteDevices.count + 1) 台设备")
                .font(.system(size: 19, weight: .semibold))
            Text("每台各有一个真实目录，共用一个池子的相对路径。谁的都在这。")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
        }
    }

    private var localCard: some View {
        card(
            name: state.library.localDevice.name,
            kind: .mac,
            presence: "本机",
            online: true,
            path: "~/LeoPool/Share",
            // 只有本机一台时「n / n 一致」是自说自话，改成陈述目录结构。
            consistency: "目录 \(state.library.subdirectories.count) 个 · 相对路径共用",
            consistencyWarning: false,
            note: broadcastNote,
            trailingButtons: [
                ("在 Finder 中显示", { state.revealRoot() })
            ]
        )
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
        let consistency = state.library.directoryConsistency(on: device.id)
        let hasMissing = !consistency.missing.isEmpty
        let pending = state.library.awaitingPickupFiles.filter { $0.originDeviceID == device.id }.count

        var noteParts: [String] = [device.presenceText()]
        if pending > 0 { noteParts.append("待取 \(pending) 个") }
        if hasMissing { noteParts.append("缺 \(consistency.missing.joined(separator: "、"))") }

        return card(
            name: device.name,
            kind: device.kind,
            presence: device.presenceText(),
            online: device.isOnline,
            path: device.rootPath,
            consistency: hasMissing
                ? "\(consistency.matched) / \(state.library.subdirectories.count) 缺 \(consistency.missing.joined(separator: "、"))"
                : "\(consistency.matched) / \(state.library.subdirectories.count) 一致",
            consistencyWarning: hasMissing,
            note: noteParts.joined(separator: " · "),
            trailingButtons: [
                ("同步", { state.syncNow() }),
                ("移除", { state.library.removeRemoteDevice(id: device.id) })
            ]
        )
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
                Spacer()
                PoolTag(text: presence, tone: online ? .online : .offline)
            }

            HStack(spacing: 6) {
                Text("本机路径")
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

            Text("不需要配对码。两台设备开机、在同一个局域网里，就会互相看见。")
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

            if state.library.remoteDevices.filter({ !$0.isLocal }).isEmpty {
                HStack(spacing: 6) {
                    PoolDot(tone: .offline, size: 6)
                    Text("还没有设备出现。本机正在广播：\(state.sync.isBroadcasting ? "是" : "否")")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
            } else {
                ForEach(state.library.remoteDevices.filter { !$0.isLocal }) { device in
                    HStack(spacing: 6) {
                        Image(systemName: device.kind.systemImage)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .frame(width: 14)
                        Text(device.name).font(.system(size: 12))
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
