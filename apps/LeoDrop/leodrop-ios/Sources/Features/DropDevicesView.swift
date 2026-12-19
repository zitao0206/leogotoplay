import SwiftUI
import LeogotoDropKit

private func dropPeerStatus(_ peer: DropPeer) -> String {
    DropL(peer.isOnline ? "在线" : "离线")
}

/// 设备：已配对设备列表、配对新设备、设备详情与解除配对。
struct DropDevicesView: View {
    @EnvironmentObject private var model: DropAppModel
    @State private var showPairing = false
    @State private var pairingStart: DropPairingFlowSheet.Start = .nearby
    @State private var detailPeer: DropPeer?
    @State private var showRename = false
    @State private var nameDraft = ""
    @State private var detailSheetHeight: CGFloat = 230

    var body: some View {
        ZStack {
            Color.dropBg.ignoresSafeArea()

            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            localCard
                            DropPairCard(text: pairEntryText) {
                                withAnimation(.easeOut(duration: 0.25)) {
                                    proxy.scrollTo("nearby", anchor: .top)
                                }
                            }

                            sectionTitle("已经配对设备")

                            if model.devices.isEmpty {
                                DropEmptyState(
                                    icon: "laptopcomputer.and.iphone",
                                    title: "还没有配对设备",
                                    detail: "在另一台设备上打开 LeoDrop，用 6 位配对码建立长期连接。"
                                )
                            } else {
                                VStack(spacing: 10) {
                                    ForEach(model.devices) { peer in
                                        deviceCard(peer)
                                    }
                                }
                                .padding(.horizontal, 20)
                                .padding(.bottom, 8)
                            }

                            sectionTitle("附近设备")
                                .id("nearby")

                            DropNearbyPeerList(horizontalPadding: 20, excludesPaired: true) { peer in
                                pairingStart = .choice(peer)
                                showPairing = true
                            }

                            Button {
                                pairingStart = .code(nil)
                                showPairing = true
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "number.square")
                                        .font(.system(size: 14, weight: .medium))
                                    Text(DropL("不知道选哪台？直接输入配对码"))
                                        .font(.system(size: 11.5, weight: .medium))
                                    Spacer(minLength: 0)
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(Color.dropInk3)
                                }
                                .foregroundStyle(Color.dropInk2)
                                .padding(.horizontal, 14)
                                .frame(height: 42)
                                .background(Color.dropCard)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .stroke(Color.dropLine, lineWidth: 0.5)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .padding(.horizontal, 20)
                            .padding(.top, 10)
                            .padding(.bottom, 28)
                        }
                    }
                    .scrollIndicators(.hidden)
                }
            }
        }
        .alert(DropL("修改本机名称"), isPresented: $showRename) {
            TextField(DropL("设备名称"), text: $nameDraft)
            Button(DropL("取消"), role: .cancel) {}
            Button(DropL("保存")) {
                _ = model.renameLocalDevice(nameDraft)
            }
        } message: {
            Text(DropL("局域网里对外报的就是这个名字；对方按它给你建收件目录。"))
        }
        .sheet(isPresented: $showPairing) {
            DropPairingFlowSheet(start: pairingStart)
                .environmentObject(model)
                .presentationDetents([.fraction(0.84)])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(22)
                .presentationBackground(Color.dropSheet)
        }
        .sheet(item: $detailPeer) { peer in
            DropDeviceDetailSheet(peer: peer, preferredHeight: $detailSheetHeight)
                .environmentObject(model)
                .presentationDetents([.height(detailSheetHeight)])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(22)
                .presentationBackground(Color.dropSheet)
        }
        .task {
            let args = ProcessInfo.processInfo.arguments
            if args.contains("-openPairing"),
               args.contains("-startTab"),
               args.contains("devices") {
                pairingStart = .nearby
                showPairing = true
            }
            model.scanNearby()
            if args.contains("-openDeviceDetail"),
               let first = model.devices.first {
                detailPeer = first
            }
        }
    }

    /// 段落标题：和 Mac 设备页一样，一行小字带上下留白。
    private func sectionTitle(_ key: String) -> some View {
        HStack {
            Text(DropL(key))
            Spacer(minLength: 0)
        }
        .font(.system(size: 11))
        .foregroundStyle(Color.dropInk3)
        .padding(.horizontal, 22)
        .padding(.top, 16)
        .padding(.bottom, 9)
    }

    /// 本机身份卡：名字、设备码、广播地址和配对码，和 Mac 设备页顶部那张对齐。
    private var localCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 11) {
                DropDeviceBadgeView(
                    deviceID: model.localID,
                    size: 42,
                    symbol: localKindSymbol
                )

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(model.localDeviceName)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Color.dropInk)
                            .lineLimit(1)
                        Button {
                            nameDraft = model.localDeviceName
                            showRename = true
                        } label: {
                            Image(systemName: "pencil")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(Color.dropInk3)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(DropL("修改本机名称"))
                    }

                    HStack(spacing: 6) {
                        DropStatusDot(online: model.responder.listeningPort != nil)
                        Text(localIdentityLine)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(Color.dropInk3)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }

                Spacer(minLength: 0)
            }

            Rectangle()
                .fill(Color.dropLine)
                .frame(height: 0.5)
                .padding(.top, 11)

            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(DropL("配对码"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.dropInk3)
                    Text(model.responder.pairingCode.isEmpty ? "—" : model.responder.pairingCode)
                        .font(.system(size: 22, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Color.dropInk)
                        .textSelection(.enabled)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(DropL("选择附近设备发起配对，或在对方设备输入此码。"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.dropInk2)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(DropL("配对码每 24 小时更换，使用后立即失效。"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.dropInk3)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(DropL("没配对的人能看见这台机器，但推不进来。"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.dropInk3)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)

                Button(DropL("换一个")) {
                    model.responder.hidePairingCode()
                    model.responder.showPairingCode()
                }
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Color(dropHex: 0xFF8A72))
                .buttonStyle(.plain)
            }
            .padding(.top, 10)

        }
        .padding(13)
        .background(Color.dropAccent.opacity(0.065))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.dropAccent.opacity(0.18), lineWidth: 0.5)
        )
        .padding(.horizontal, 20)
        .task {
            while !Task.isCancelled {
                model.responder.showPairingCode()
                do { try await Task.sleep(for: .seconds(1)) } catch { break }
            }
        }
    }

    private var localKindSymbol: String {
        #if targetEnvironment(macCatalyst)
        return "laptopcomputer"
        #else
        return UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
        #endif
    }

    /// 配对入口卡片只有一行字：还没配过就是一句提示，配过就直接是动作名。
    private var pairEntryText: String {
        model.devices.isEmpty
            ? DropL("还没有配对任何设备，点击去配对设备。")
            : DropL("去配对设备")
    }

    /// 本机身份：本机 · 设备码 · 局域网地址和端口。
    private var localIdentityLine: String {
        var parts = [DropL("本机"), DropDeviceBadge.code(for: model.localID)]
        if let address = DropHostAddress.hostPort(model.responder.listeningPort) {
            parts.append(address)
        }
        return parts.joined(separator: " · ")
    }

    private func deviceCard(_ peer: DropPeer) -> some View {
        Button {
            detailPeer = peer
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 11) {
                    DropDeviceBadgeView(
                        deviceID: peer.peerID ?? peer.id,
                        size: 42,
                        symbol: DropDeviceGlyph.symbol(for: peer.name)
                    )

                    VStack(alignment: .leading, spacing: 3) {
                        Text(model.shortName(peer.name))
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Color.dropInk)
                            .lineLimit(1)
                        HStack(spacing: 5) {
                            DropStatusDot(online: peer.isOnline)
                            Text(dropPeerStatus(peer))
                                .font(.system(size: 11.5))
                                .foregroundStyle(Color.dropInk3)
                            Text("·")
                                .font(.system(size: 11.5))
                                .foregroundStyle(Color(dropHex: 0x62626A))
                            Text(dropDeviceCode(peer))
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(Color(dropHex: 0x8E8E96))
                                .tracking(0.5)
                            if let address = dropPeerEndpoint(peer) {
                                Text("·")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(Color(dropHex: 0x62626A))
                                Text(address)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(Color.dropInk3)
                            }
                        }
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    }

                    Spacer(minLength: 0)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color(dropHex: 0x62626A))
                }

            }
            .padding(14)
            .background(Color.dropCard)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.dropLine, lineWidth: 0.5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct DropPairCard: View {
    /// 只有一个入口，文案随「有没有配对过设备」切换。
    let text: String
    let action: () -> Void

    var body: some View {
        Button { action() } label: {
            HStack(spacing: 11) {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color.dropAccent.opacity(0.13))
                    .frame(width: 38, height: 38)
                    .overlay(
                        Image(systemName: "plus")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(Color(dropHex: 0xFF8A72))
                    )

                Text(text)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(Color.dropInk)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 0)

                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color(dropHex: 0x8B6A63))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .background(Color.dropAccent.opacity(0.065))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color.dropAccent.opacity(0.18), lineWidth: 0.5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 20)
        .padding(.top, 6)
    }
}

// MARK: - 附近设备行

/// 名字可以重名（两台都叫「iPhone」），地址才是唯一的那台。
@MainActor
private func dropPeerListTitle(_ peer: DropPeerInfo, model: DropAppModel) -> String {
    let name = model.shortName(peer.name).trimmingCharacters(in: .whitespacesAndNewlines)
    let generic: Set<String> = ["", "另一台设备", "Another device", "Unknown device"]
    guard generic.contains(name) else { return name }
    let kind = dropPeerKindLabel(peer)
    let suffix = String(peer.id.suffix(4)).uppercased()
    return "\(kind) \(suffix)"
}

private func dropPeerKindLabel(_ peer: DropPeerInfo) -> String {
    switch peer.kind.lowercased() {
    case "mac": return "Mac"
    case "pad", "ipad": return "iPad"
    case "phone", "iphone": return "iPhone"
    default: return "Device"
    }
}

/// 和设备卡左上角大图标同一套语义，小号再标一次，免得列表里一眼看不出是 Mac 还是 iPhone。
private func dropPeerKindSymbol(_ peer: DropPeerInfo) -> String {
    switch peer.kind.lowercased() {
    case "mac": return "laptopcomputer"
    case "pad", "ipad": return "ipad"
    case "phone", "iphone": return "iphone"
    default: return "questionmark.circle"
    }
}

private func dropPeerAddressText(_ peer: DropPeerInfo) -> String {
    guard let host = peer.host, !host.isEmpty else { return DropL("正在识别地址…") }
    return host
}

/// 附近可配对设备：设备管理页内联在「已经配对设备」下方，配对面板里也复用同一套行样式。
struct DropNearbyPeerList: View {
    @EnvironmentObject private var model: DropAppModel
    var horizontalPadding: CGFloat = 16
    /// 设备页把「已经配对」单独列开，附近这里就不再重复已配对的机器。
    var excludesPaired = false
    var rowBackground: Color = Color.dropSheetRow
    var borderColor: Color = Color.white.opacity(0.07)
    let onPick: (DropPeerInfo) -> Void

    var body: some View {
        let peers = model.pairingPeers.filter { peer in
            !excludesPaired || !model.devices.contains { $0.peerID == peer.id }
        }
        if peers.isEmpty {
            VStack(spacing: 8) {
                if model.isScanning {
                    ProgressView()
                        .controlSize(.small)
                        .tint(Color.dropInk2)
                        .padding(.bottom, 2)
                }
                Text(DropL(model.isScanning ? "正在搜索附近设备…" : "附近没有新的可配对设备。"))
                Text(DropL("让另一台设备打开 LeoDrop 后再试。"))
            }
            .font(.system(size: 11.5))
            .foregroundStyle(Color.dropInk3)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            .padding(.vertical, 30)
        } else {
            VStack(spacing: 0) {
                ForEach(Array(peers.enumerated()), id: \.element.id) { index, peer in
                    HStack(spacing: 11) {
                        DropDeviceBadgeView(
                            deviceID: peer.id,
                            size: 38,
                            symbol: dropPeerKindSymbol(peer)
                        )
                        VStack(alignment: .leading, spacing: 3) {
                            Text(dropPeerListTitle(peer, model: model))
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(Color.dropInk)
                                .lineLimit(1)
                            // 名字已经在上一行，这里只留状态、设备码和地址，和三处设备卡一个口径。
                            HStack(spacing: 5) {
                                DropStatusDot(online: true)
                                Text(DropDeviceBadge.code(for: peer.id))
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(Color(dropHex: 0x8E8E96))
                                    .tracking(0.5)
                                Text("·")
                                    .foregroundStyle(Color(dropHex: 0x62626A))
                                Text(dropPeerAddressText(peer))
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(Color.dropInk3)
                                    .lineLimit(1)
                            }
                            .font(.system(size: 11.5))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        }
                        Spacer(minLength: 0)
                        Button {
                            onPick(peer)
                        } label: {
                            Text(DropL(model.devices.contains { $0.peerID == peer.id } ? "重新配对" : "配对"))
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 13)
                                .frame(height: 30)
                                .background(Color.dropAccent)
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
            .background(rowBackground)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(borderColor, lineWidth: 0.5)
            )
            .padding(.horizontal, horizontalPadding)
        }
    }
}

// MARK: - 配对新设备

struct DropPairingFlowSheet: View {
    /// 打开时先落在哪一步：附近列表、直接输码，或某台设备的配对方式选择。
    enum Start {
        case nearby
        case code(DropPeerInfo?)
        case choice(DropPeerInfo)
    }

    @EnvironmentObject private var model: DropAppModel
    @Environment(\.dismiss) private var dismiss

    var start: Start = .nearby

    @State private var target: DropPeerInfo?
    @State private var choicePeer: DropPeerInfo?
    @State private var requestingPeer: DropPeerInfo?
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
        .onAppear {
            model.scanNearby()
            switch start {
            case .nearby:
                break
            case .code(let peer):
                if let peer { target = peer } else { directCodeEntry = true }
            case .choice(let peer):
                choicePeer = peer
            }
            // 调试入口：截图和自测直接落到输码页，省掉两步点击。
            if ProcessInfo.processInfo.arguments.contains("-openCodeEntry") {
                directCodeEntry = true
            }
        }
        .sheet(item: $choicePeer) { peer in
            DropPairChoiceSheet(peer: peer) {
                requestPair(peer)
            } onCode: {
                target = peer
                code = ""
                errorText = nil
            }
            .presentationDetents([.height(288)])
            .presentationDragIndicator(.visible)
        }
        .overlay {
            if let requestingPeer {
                ZStack {
                    Color.black.opacity(0.55).ignoresSafeArea()
                    VStack(spacing: 10) {
                        ProgressView()
                            .controlSize(.small)
                            .tint(Color.dropInk2)
                        Text(String(format: DropL("已向 %@ 发起连接，等待对方确认…"),
                                    model.shortName(requestingPeer.name)))
                            .font(.system(size: 12))
                            .foregroundStyle(Color.dropInk2)
                            .multilineTextAlignment(.center)
                        Button(phrase("取消", "Cancel")) {
                            self.requestingPeer = nil
                        }
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.dropInk3)
                        .buttonStyle(.plain)
                    }
                    .padding(20)
                    .frame(maxWidth: 280)
                    .background(Color.dropSheetRow)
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
            DropSheetHeader(
                title: "配对新设备",
                subtitle: "请在两台设备上打开 LeoDrop，并同时开启蓝牙和 Wi-Fi，或将两台设备连接到同一局域网。"
            )
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 12)

            HStack {
                Text(DropL("本机配对码"))
                Spacer()
                Text(model.responder.pairingCode).monospacedDigit().bold()
            }
            .padding(.vertical, 10)
            .task {
                while !Task.isCancelled {
                    model.responder.showPairingCode()
                    do { try await Task.sleep(for: .seconds(1)) } catch { break }
                }
            }
            .onDisappear { model.responder.hidePairingCode() }

            ScrollView {
                nearbyDevices
            }
            .scrollBounceBehavior(.basedOnSize)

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
                        .foregroundStyle(Color.dropInk3)
                }
                .foregroundStyle(Color.dropInk2)
                .padding(.horizontal, 14)
                .frame(height: 42)
                .background(Color.dropSheetRow)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.white.opacity(0.07), lineWidth: 0.5)
                )
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
            .padding(.top, 10)

            DropSheetNote(text: DropL("选择附近设备配对，也可以重新配对。"))
                .padding(.horizontal, 4)

            DropSheetActions {
                DropSheetButton(title: "取消", style: .ghost) { dismiss() }
            }
        }
    }

    private var nearbyDevices: some View {
        DropNearbyPeerList(horizontalPadding: 16) { peer in
            choicePeer = peer
        }
    }


    private func codeEntry(_ target: DropPeerInfo?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            DropSheetHeader(
                title: "输入配对码",
                subtitle: target.map {
                    String(format: DropL("在 %@ 上查看并输入 6 位配对码。"), model.shortName($0.name))
                } ?? DropL("输入目标设备上显示的 6 位配对码，LeoDrop 会自动找到它。"),
                centered: true
            )

            if let target {
                HStack(spacing: 11) {
                    DropDeviceBadgeView(deviceID: target.id, size: 38, symbol: peerKindSymbol(target))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(peerTitle(target))
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(Color.dropInk)
                            .lineLimit(1)
                        HStack(spacing: 5) {
                            DropStatusDot(online: true)
                            Image(systemName: peerKindSymbol(target))
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(Color.dropInk3)
                            Text("\(peerTitle(target)) · \(peerAddressText(target)) · \(DropL("等待确认"))")
                                .font(.system(size: 10.5))
                                .foregroundStyle(Color.dropInk3)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(Color.dropSheetRow)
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
                    .accessibilityLabel(DropL("配对码"))

                HStack(spacing: 7) {
                    ForEach(0..<6, id: \.self) { index in
                        let chars = Array(code)
                        Text(index < chars.count ? String(chars[index]) : "")
                            .font(.system(size: 23, weight: .semibold).monospacedDigit())
                            .foregroundStyle(Color.dropInk)
                            .frame(width: 44, height: 54)
                            .background(codeFocused ? Color(dropHex: 0x292A31) : Color.dropSheetRow)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(
                                        errorText != nil
                                            ? Color.dropRed.opacity(0.7)
                                            : (codeFocused ? Color.dropAccent.opacity(0.72) : Color.white.opacity(0.09)),
                                        lineWidth: codeFocused ? 1 : 0.5
                                    )
                            )
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { codeFocused = true }
            }
            // 撑满可用宽度：只剩格子时 VStack 的左对齐会把整排码格带到左边。
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 6)

            if let errorText {
                Text(errorText)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.dropRed)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, 4)
            } else {
                Text(DropL("输入目标设备上显示的 6 位数字。"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.dropLabel)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, 4)
            }

            DropSheetActions {
                DropSheetButton(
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
                    DropSheetButton(title: phrase("返回", "Back"), style: .ghost) {
                        directCodeEntry = false
                        code = ""
                        errorText = nil
                    }
                } else {
                    DropSheetButton(title: "取消", style: .ghost) { dismiss() }
                }
            }
        }
        // 进来就是要填码：等 sheet 滑入动画结束再聚焦，否则键盘会被当场收回去。
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                guard code.count < 6 else { return }
                codeFocused = true
            }
        }
    }

    private func pair(with peer: DropPeerInfo) {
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
    private func requestPair(_ peer: DropPeerInfo) {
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

    // 选中一台设备后问一句「怎么配」。以前用系统动作表，从底部滑出的是一块和 App 不成一套的白卡。
    // 现在跟别的确认动作一样走底部 sheet。
    private struct DropPairChoiceSheet: View {
        @EnvironmentObject private var model: DropAppModel
        @Environment(\.dismiss) private var dismiss

        let peer: DropPeerInfo
        let onRequest: () -> Void
        let onCode: () -> Void

        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                DropSheetHeader(
                    title: String(format: DropL("和 %@ 配对"), model.shortName(peer.name)),
                    subtitle: DropL("有配对码就自己输入，立刻连上；没有码就请对方确认。")
                )

                DropActionCard {
                    DropActionRow(title: DropL("发送配对请求"), icon: "paperplane") {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) { onRequest() }
                    }
                    DropActionRow(title: DropL("有配对码，直接去配对"), icon: "number") {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) { onCode() }
                    }
                    DropActionRow(title: phrase("取消", "Cancel"), icon: "xmark", showsDivider: false) {
                        dismiss()
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.bottom, 14)
        }

        private func phrase(_ zh: String, _: String) -> String { DropL(zh) }
    }

    /// 不知道列表里哪台是目标设备时，只拿配对码让 LeoDrop 逐台试。
    private func pairByCode() {
        guard !isPairing, code.count == 6 else { return }
        // 附近有多台时不广播配对码：先回列表让用户选，避免码被别的设备看到。
        guard model.codePairingCandidateCount <= 1 else {
            model.toast = DropAppModel.multiplePairCandidatesHint
            dismiss()
            return
        }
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

    private func phrase(_ zh: String, _: String) -> String { DropL(zh) }

    private func peerKindSymbol(_ peer: DropPeerInfo) -> String { dropPeerKindSymbol(peer) }

    private func peerAddressText(_ peer: DropPeerInfo) -> String { dropPeerAddressText(peer) }

    private func peerTitle(_ peer: DropPeerInfo) -> String { dropPeerListTitle(peer, model: model) }
}

// MARK: - 设备详情

private struct DropDeviceDetailSheet: View {
    let peer: DropPeer
    @Binding var preferredHeight: CGFloat
    @EnvironmentObject private var model: DropAppModel
    @Environment(\.dismiss) private var dismiss

    @State private var mode: Mode = .actions
    @State private var nameDraft: String
    @FocusState private var nameFocused: Bool

    private enum Mode {
        case actions, rename, unpair
    }

    init(peer: DropPeer, preferredHeight: Binding<CGFloat>) {
        self.peer = peer
        _preferredHeight = preferredHeight
        _nameDraft = State(initialValue: peer.name)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {

            switch mode {
            case .actions:
                DropSheetHeader(
                    title: model.shortName(peer.name),
                    subtitle: "\(dropPeerStatus(peer)) · \(DropL("设备码")) \(dropDeviceCode(peer))"
                )

                DropActionCard {
                    DropActionRow(title: "解除配对", icon: "lock.open", role: .danger) {
                        mode = .unpair
                    }
                    DropActionRow(title: "重命名", icon: "pencil") {
                        mode = .rename
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { nameFocused = true }
                    }
                    DropActionRow(title: "取消", icon: "xmark", showsDivider: false) {
                        dismiss()
                    }
                }

            case .rename:
                DropSheetHeader(
                    title: "重命名设备",
                    subtitle: "新名称会同步显示在设备列表和池子里。"
                )

                TextField("设备名称", text: $nameDraft)
                    .focused($nameFocused)
                    .font(.system(size: 15))
                    .foregroundStyle(Color.dropInk)
                    .padding(.horizontal, 12)
                    .frame(height: 44)
                    .background(Color.dropSheetRow)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(Color.white.opacity(0.08), lineWidth: 0.5)
                    )
                    .padding(.horizontal, 20)

                DropSheetActions {
                    DropSheetButton(title: "保存", style: .primary) {
                        let value = nameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !value.isEmpty else { return }
                        model.renamePeer(peer, to: value)
                        dismiss()
                    }
                    DropSheetButton(title: "取消", style: .ghost) { mode = .actions }
                }

            case .unpair:
                DropSheetHeader(
                    title: "解除与 \(model.shortName(peer.name)) 的配对？",
                    subtitle: "解除后，这台设备会从池子和设备列表移除；已接收的文件仍保留在本机。"
                )

                DropSheetActions {
                    DropSheetButton(title: "解除配对", style: .danger) {
                        model.unpair(peer)
                        dismiss()
                    }
                    DropSheetButton(title: "取消", style: .ghost) { mode = .actions }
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
