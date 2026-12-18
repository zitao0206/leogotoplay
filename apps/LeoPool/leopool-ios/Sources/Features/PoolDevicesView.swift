import SwiftUI
import LeogotoPoolKit

private func poolPeerStatus(_ peer: PoolPeer) -> String {
    "\(PoolL(peer.isOnline ? "在线" : "离线")) · \(PoolL(peer.addressText))"
}

/// 设备：已配对设备列表、配对新设备、设备详情与解除配对。
struct PoolDevicesView: View {
    @EnvironmentObject private var model: PoolAppModel
    @State private var showPairing = false
    @State private var detailPeer: PoolPeer?
    @State private var detailSheetHeight: CGFloat = 230

    var body: some View {
        ZStack {
            Color.poolBg.ignoresSafeArea()

            VStack(spacing: 0) {
                PoolTopBar(title: "设备") {
                    PoolOnlineBadge(count: model.onlinePeerCount)
                }

                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        pairBar

                        HStack {
                            Text(String(format: PoolL("%lld 台已配对"), model.devices.count))
                            Spacer()
                            Text(model.devices.isEmpty ? "还没有设备" : "点卡查看详情")
                        }
                        .font(.system(size: 11))
                        .foregroundStyle(Color.poolInk3)
                        .padding(.horizontal, 22)
                        .padding(.top, 12)
                        .padding(.bottom, 9)

                        if model.devices.isEmpty {
                            PoolEmptyState(
                                icon: "laptopcomputer.and.iphone",
                                title: "还没有配对设备",
                                detail: "在另一台设备上打开 LeoPool，用 6 位配对码建立长期连接。"
                            )
                        } else {
                            VStack(spacing: 10) {
                                ForEach(model.devices) { peer in
                                    deviceCard(peer)
                                }
                            }
                            .padding(.horizontal, 20)
                            .padding(.bottom, 26)
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
        }
        .sheet(isPresented: $showPairing) {
            PoolPairingFlowSheet()
                .environmentObject(model)
                .presentationDetents([.fraction(0.84)])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(22)
                .presentationBackground(Color.poolSheet)
        }
        .sheet(item: $detailPeer) { peer in
            PoolDeviceDetailSheet(peer: peer, preferredHeight: $detailSheetHeight)
                .environmentObject(model)
                .presentationDetents([.height(detailSheetHeight)])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(22)
                .presentationBackground(Color.poolSheet)
        }
        .task {
            let args = ProcessInfo.processInfo.arguments
            if args.contains("-openPairing"),
               args.contains("-startTab"),
               args.contains("devices") {
                showPairing = true
            }
            if args.contains("-openDeviceDetail"),
               let first = model.devices.first {
                detailPeer = first
            }
        }
    }

    private var pairBar: some View {
        Button {
            showPairing = true
        } label: {
            HStack(spacing: 11) {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color.poolAccent.opacity(0.13))
                    .frame(width: 38, height: 38)
                    .overlay(
                        Image(systemName: "plus")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(Color(poolHex: 0xFF8A72))
                    )

                VStack(alignment: .leading, spacing: 2) {
                    Text(PoolL("配对新设备"))
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(Color.poolInk)
                    Text(PoolL("搜索同一 Wi-Fi 下的 Mac、iPhone 或 iPad"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.poolInk3)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)

                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color(poolHex: 0x8B6A63))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .background(Color.poolAccent.opacity(0.065))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color.poolAccent.opacity(0.18), lineWidth: 0.5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 20)
        .padding(.top, 6)
    }

    private func deviceCard(_ peer: PoolPeer) -> some View {
        Button {
            detailPeer = peer
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 11) {
                    PoolDeviceGlyph(name: peer.name, size: 42)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(model.shortName(peer.name))
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Color.poolInk)
                            .lineLimit(1)
                        HStack(spacing: 6) {
                            PoolStatusDot(online: peer.isOnline)
                            Text(poolPeerStatus(peer))
                                .font(.system(size: 11.5))
                                .foregroundStyle(Color.poolInk3)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 0)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color(poolHex: 0x62626A))
                }

                Text(poolFingerprint(peer))
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(Color(poolHex: 0x6D6D75))
                    .lineLimit(1)
                    .padding(.top, 10)
                    .padding(.leading, 53)
            }
            .padding(14)
            .background(Color.poolCard)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.poolLine, lineWidth: 0.5)
            )
            .overlay(alignment: .topLeading) {
                // 指纹上方细分隔线，和设计稿的路径行保持一致。
                Rectangle()
                    .fill(Color.poolLine)
                    .frame(height: 0.5)
                    .padding(.leading, 67)
                    .padding(.trailing, 14)
                    .offset(y: 64)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 配对新设备

struct PoolPairingFlowSheet: View {
    @EnvironmentObject private var model: PoolAppModel
    @Environment(\.dismiss) private var dismiss

    @State private var target: PoolPeerInfo?
    @State private var choicePeer: PoolPeerInfo?
    @State private var requestingPeer: PoolPeerInfo?
    @State private var directCodeEntry = false
    @State private var code = ""
    @State private var errorText: String?
    @State private var isPairing = false
    @FocusState private var codeFocused: Bool

    var body: some View {
        VStack(spacing: 0) {

            if let target {
                codeEntry(target)
            } else if directCodeEntry {
                codeEntry(nil)
            } else {
                nearbyList
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .onAppear { model.scanNearby() }
        .confirmationDialog(
            phrase("和 \(choicePeer.map { model.shortName($0.name) } ?? "这台设备") 配对",
                   "Pair with \(choicePeer.map { model.shortName($0.name) } ?? "this device")"),
            isPresented: Binding(
                get: { choicePeer != nil },
                set: { if !$0 { choicePeer = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(phrase("有对方的配对码，输入立即配对", "I have the pairing code")) {
                if let peer = choicePeer {
                    target = peer
                    code = ""
                    errorText = nil
                }
                choicePeer = nil
            }
            Button(phrase("没有配对码，让对方确认", "No code — ask the other device")) {
                if let peer = choicePeer {
                    requestPair(peer)
                }
                choicePeer = nil
            }
            Button(phrase("取消", "Cancel"), role: .cancel) { choicePeer = nil }
        } message: {
            Text(phrase("输入配对码可以立刻建立连接；没有码就请对方在弹框里点确认。",
                        "Enter the code to connect instantly, or ask the other device to confirm."))
        }
        .overlay {
            if let requestingPeer {
                ZStack {
                    Color.black.opacity(0.55).ignoresSafeArea()
                    VStack(spacing: 10) {
                        ProgressView()
                            .controlSize(.small)
                            .tint(Color.poolInk2)
                        Text(phrase("已向 \(model.shortName(requestingPeer.name)) 发起连接，等待对方确认…",
                                    "Waiting for \(model.shortName(requestingPeer.name)) to confirm…"))
                            .font(.system(size: 12))
                            .foregroundStyle(Color.poolInk2)
                            .multilineTextAlignment(.center)
                        Button(phrase("取消", "Cancel")) {
                            self.requestingPeer = nil
                        }
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.poolInk3)
                        .buttonStyle(.plain)
                    }
                    .padding(20)
                    .frame(maxWidth: 280)
                    .background(Color.poolSheetRow)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }
        }
        .onChange(of: code) { _, value in
            let filtered = String(value.filter(\.isNumber).prefix(6))
            if filtered != value { code = filtered }
        }
    }

    private var nearbyList: some View {
        VStack(alignment: .leading, spacing: 0) {
            PoolSheetHeader(
                title: "配对新设备",
                subtitle: "确保设备在同一 Wi-Fi，并已打开 LeoPool。"
            )

            let peers = model.unpairedNearbyPeers
            if peers.isEmpty {
                VStack(spacing: 8) {
                    if model.isScanning {
                        ProgressView()
                            .controlSize(.small)
                            .tint(Color.poolInk2)
                            .padding(.bottom, 2)
                    }
                    Text(model.isScanning ? "正在搜索附近设备…" : "附近没有新的可配对设备。")
                    Text(PoolL("让另一台设备打开 LeoPool 后再试。"))
                }
                .font(.system(size: 11.5))
                .foregroundStyle(Color.poolInk3)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 24)
                .padding(.vertical, 34)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(peers.enumerated()), id: \.element.id) { index, peer in
                        HStack(spacing: 11) {
                            PoolDeviceGlyph(name: peerTitle(peer), size: 38, accented: false)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(peerTitle(peer))
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundStyle(Color.poolInk)
                                    .lineLimit(1)
                                HStack(spacing: 5) {
                                    PoolStatusDot(online: true)
                                    Text("\(peerKindLabel(peer)) · \(peerIDSuffix(peer)) · \(PoolL("同一 Wi-Fi · 可配对"))")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(Color.poolInk3)
                                        .lineLimit(1)
                                }
                            }
                            Spacer(minLength: 0)
                            Button {
                                choicePeer = peer
                            } label: {
                                Text(PoolL("配对"))
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 13)
                                    .frame(height: 30)
                                    .background(Color.poolAccent)
                                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 13)
                        .overlay(alignment: .bottom) {
                            if index < peers.count - 1 {
                                Rectangle()
                                    .fill(Color.white.opacity(0.06))
                                    .frame(height: 0.5)
                            }
                        }
                    }
                }
                .background(Color.poolSheetRow)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Color.white.opacity(0.07), lineWidth: 0.5)
                )
                .padding(.horizontal, 16)
            }

            Button {
                target = nil
                code = ""
                errorText = nil
                directCodeEntry = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "number.square")
                        .font(.system(size: 14, weight: .medium))
                    Text(phrase("不知道选哪台？直接输入配对码",
                                "Not sure which one? Enter the pairing code"))
                        .font(.system(size: 11.5, weight: .medium))
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.poolInk3)
                }
                .foregroundStyle(Color.poolInk2)
                .padding(.horizontal, 14)
                .frame(height: 42)
                .background(Color.poolSheetRow)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.white.opacity(0.07), lineWidth: 0.5)
                )
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
            .padding(.top, 10)

            PoolSheetNote(text: "只展示附近可被发现、且尚未配对的设备。")
                .padding(.horizontal, 4)

            PoolSheetActions {
                PoolSheetButton(title: "取消", style: .ghost) { dismiss() }
            }
        }
    }

    private func codeEntry(_ target: PoolPeerInfo?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            PoolSheetHeader(
                title: "输入配对码",
                subtitle: target.map {
                    "在 \(model.shortName($0.name)) 上查看并输入 6 位配对码。"
                } ?? phrase(
                    "输入目标设备上显示的 6 位配对码，LeoPool 会自动找到它。",
                    "Enter the 6-digit code shown on the target device; LeoPool will find it automatically."
                )
            )

            if let target {
                HStack(spacing: 11) {
                    PoolDeviceGlyph(name: peerTitle(target), size: 38, accented: false)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(peerTitle(target))
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(Color.poolInk)
                            .lineLimit(1)
                        HStack(spacing: 5) {
                            PoolStatusDot(online: true)
                            Text("\(peerKindLabel(target)) · \(peerIDSuffix(target)) · \(PoolL("同一 Wi-Fi · 等待确认"))")
                                .font(.system(size: 10.5))
                                .foregroundStyle(Color.poolInk3)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(Color.poolSheetRow)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Color.white.opacity(0.07), lineWidth: 0.5)
                )
                .padding(.horizontal, 16)
            }

            ZStack {
                TextField("", text: $code)
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode)
                    .focused($codeFocused)
                    .frame(width: 1, height: 1)
                    .opacity(0.01)
                    .accessibilityLabel(PoolL("配对码"))

                HStack(spacing: 7) {
                    ForEach(0..<6, id: \.self) { index in
                        let chars = Array(code)
                        Text(index < chars.count ? String(chars[index]) : "")
                            .font(.system(size: 23, weight: .semibold).monospacedDigit())
                            .foregroundStyle(Color.poolInk)
                            .frame(width: 44, height: 54)
                            .background(codeFocused ? Color(poolHex: 0x292A31) : Color.poolSheetRow)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(
                                        errorText != nil
                                            ? Color.poolRed.opacity(0.7)
                                            : (codeFocused ? Color.poolAccent.opacity(0.72) : Color.white.opacity(0.09)),
                                        lineWidth: codeFocused ? 1 : 0.5
                                    )
                            )
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { codeFocused = true }
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 6)

            if let errorText {
                Text(errorText)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.poolRed)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, 4)
            } else {
                Text(PoolL("输入目标设备上显示的 6 位数字。"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.poolLabel)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, 4)
            }

            PoolSheetActions {
                PoolSheetButton(
                    title: "配对",
                    style: .primary,
                    isLoading: isPairing,
                    isDisabled: code.count != 6
                ) {
                    if let target {
                        pair(with: target)
                    } else {
                        pairByCode()
                    }
                }
                if target == nil {
                    PoolSheetButton(title: phrase("返回", "Back"), style: .ghost) {
                        directCodeEntry = false
                        code = ""
                        errorText = nil
                    }
                } else {
                    PoolSheetButton(title: "取消", style: .ghost) { dismiss() }
                }
            }
        }
    }

    private func pair(with peer: PoolPeerInfo) {
        guard !isPairing, code.count == 6 else { return }
        isPairing = true
        errorText = nil
        Task { @MainActor in
            let ok = await model.completePairing(pin: code, peer: peer)
            isPairing = false
            if ok {
                dismiss()
            } else {
                errorText = model.toast ?? phrase("配对没成，再试一次", "Pairing failed. Try again.")
                code = ""
                codeFocused = true
            }
        }
    }

    /// 不用码：请对方弹框确认，确认后自动建立连接。
    private func requestPair(_ peer: PoolPeerInfo) {
        requestingPeer = peer
        Task { @MainActor in
            let ok = await model.requestPair(peer: peer)
            requestingPeer = nil
            if ok {
                dismiss()
            } else {
                errorText = model.toast
            }
        }
    }

    /// 不知道列表里哪台是目标设备时，只拿配对码让 LeoPool 逐台试。
    private func pairByCode() {
        guard !isPairing, code.count == 6 else { return }
        isPairing = true
        errorText = nil
        Task { @MainActor in
            let ok = await model.completePairing(pin: code)
            isPairing = false
            if ok {
                dismiss()
            } else {
                errorText = model.toast ?? phrase(
                    "配对码不对，或目标设备不在附近。",
                    "The code is wrong, or the target device is not nearby."
                )
                code = ""
                codeFocused = true
            }
        }
    }

    private func phrase(_ zh: String, _ en: String) -> String {
        model.appLanguage == "简体中文" ? zh : en
    }

    private func peerKindLabel(_ peer: PoolPeerInfo) -> String {
        switch peer.kind.lowercased() {
        case "mac": return "Mac"
        case "pad", "ipad": return "iPad"
        case "phone", "iphone": return "iPhone"
        default: return "Device"
        }
    }

    private func peerIDSuffix(_ peer: PoolPeerInfo) -> String {
        String(peer.id.suffix(4)).uppercased()
    }

    private func peerTitle(_ peer: PoolPeerInfo) -> String {
        let name = model.shortName(peer.name).trimmingCharacters(in: .whitespacesAndNewlines)
        let generic: Set<String> = ["", "另一台设备", "Another device", "Unknown device"]
        guard generic.contains(name) else { return name }
        return "\(peerKindLabel(peer)) \(peerIDSuffix(peer))"
    }
}

// MARK: - 设备详情

private struct PoolDeviceDetailSheet: View {
    let peer: PoolPeer
    @Binding var preferredHeight: CGFloat
    @EnvironmentObject private var model: PoolAppModel
    @Environment(\.dismiss) private var dismiss

    @State private var mode: Mode = .actions
    @State private var nameDraft: String
    @FocusState private var nameFocused: Bool

    private enum Mode {
        case actions, rename, unpair
    }

    init(peer: PoolPeer, preferredHeight: Binding<CGFloat>) {
        self.peer = peer
        _preferredHeight = preferredHeight
        _nameDraft = State(initialValue: peer.name)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {

            switch mode {
            case .actions:
                PoolSheetHeader(
                    title: model.shortName(peer.name),
                    subtitle: poolPeerStatus(peer)
                )

                PoolActionCard {
                    PoolActionRow(title: "解除配对", icon: "lock.open", role: .danger) {
                        mode = .unpair
                    }
                    PoolActionRow(title: "重命名", icon: "pencil") {
                        mode = .rename
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { nameFocused = true }
                    }
                    PoolActionRow(title: "取消", icon: "xmark", showsDivider: false) {
                        dismiss()
                    }
                }

            case .rename:
                PoolSheetHeader(
                    title: "重命名设备",
                    subtitle: "新名称会同步显示在设备列表和池子里。"
                )

                TextField("设备名称", text: $nameDraft)
                    .focused($nameFocused)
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
                        let value = nameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !value.isEmpty else { return }
                        model.renamePeer(peer, to: value)
                        dismiss()
                    }
                    PoolSheetButton(title: "取消", style: .ghost) { mode = .actions }
                }

            case .unpair:
                PoolSheetHeader(
                    title: "解除与 \(model.shortName(peer.name)) 的配对？",
                    subtitle: "解除后，这台设备会从池子和设备列表移除；已接收的文件仍保留在本机。"
                )

                PoolSheetActions {
                    PoolSheetButton(title: "解除配对", style: .danger) {
                        model.unpair(peer)
                        dismiss()
                    }
                    PoolSheetButton(title: "取消", style: .ghost) { mode = .actions }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.bottom, 14)
        .onAppear { preferredHeight = sheetHeight(for: mode) }
        .onChange(of: mode) { _, value in
            withAnimation(.easeOut(duration: 0.18)) {
                preferredHeight = sheetHeight(for: value)
            }
        }
    }

    private func sheetHeight(for mode: Mode) -> CGFloat {
        switch mode {
        case .actions: return 230
        case .rename: return 280
        case .unpair: return 220
        }
    }
}
