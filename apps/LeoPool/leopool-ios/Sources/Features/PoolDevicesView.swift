import SwiftUI
import LeogotoPoolKit

struct PoolDevicesView: View {
    @EnvironmentObject private var model: PoolAppModel
    @State private var showPairing = false
    @State private var manualHost = ""
    @State private var manualPort = ""
    @State private var manualError: String?
    /// 直连地址两个输入框共用一份焦点，键盘收不收得回来靠它。
    @FocusState private var focusedField: ManualField?
    @State private var showRename = false
    @State private var nameDraft = ""
    @Environment(\.openURL) private var openURL

    private enum ManualField: Hashable {
        case host, port
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.poolBg.ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        localCard

                        if !model.devices.isEmpty {
                            VStack(alignment: .leading, spacing: 7) {
                                PoolSectionTitle(text: "已配对 · \(model.devices.count)")
                                ForEach(model.devices) { peer in
                                    peerCard(peer)
                                }
                            }
                        }

                        nearbyCard
                        manualCard

                        Text("配对是长期关系。对方能被发现，但只有输对了配对码才会进这个列表，之后才能收发。")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Color.poolInk3)
                            .padding(.horizontal, 4)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .padding(.bottom, 120)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .alert("修改设备名称", isPresented: $showRename) {
                TextField("设备名称", text: $nameDraft)
                Button("取消", role: .cancel) {}
                Button("保存") { model.renameLocalDevice(nameDraft) }
            } message: {
                Text("Mac 上按这个名字建收件目录 Accept/<名字>/。默认取系统里的设备名。")
            }
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { focusedField = nil }
                        .font(.system(size: 15, weight: .medium))
                }
            }
            .navigationTitle("设备")
            .navigationBarTitleDisplayMode(.large)
            .toolbarBackground(Color.poolBg, for: .navigationBar)
            .task {
                if ProcessInfo.processInfo.arguments.contains("-openPairing") {
                    showPairing = true
                }
            }
            .sheet(isPresented: $showPairing) {
                PoolPairingSheet()
                    .environmentObject(model)
                    .presentationDetents([.large])
                    .presentationDragIndicator(.hidden)
            }
        }
    }

    /// mDNS 发现不到（路由器隔离了组播、或本地网络权限没开）时的直连入口。
    private var manualCard: some View {
        PoolCard {
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 11) {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(Color.poolInk.opacity(0.06))
                        .frame(width: 42, height: 42)
                        .overlay(
                            Image(systemName: "point.3.connected.trianglepath.dotted")
                                .font(.system(size: 15))
                                .foregroundStyle(Color.poolInk2)
                        )
                    VStack(alignment: .leading, spacing: 3) {
                        Text("按地址直接连")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Color.poolInk)
                        Text("同一个 Wi-Fi 却搜不到时用这个")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.poolInk3)
                    }
                    Spacer()
                }

                HStack(spacing: 8) {
                    TextField("192.168.1.10", text: $manualHost)
                        .focused($focusedField, equals: .host)
                        .submitLabel(.next)
                        .onSubmit { focusedField = .port }
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.numbersAndPunctuation)
                        .font(.system(size: 14, design: .monospaced))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 10)
                        .background(Color.poolInk.opacity(0.05))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                    TextField("端口", text: $manualPort)
                        .focused($focusedField, equals: .port)
                        .keyboardType(.numberPad)
                        .font(.system(size: 14, design: .monospaced))
                        .multilineTextAlignment(.center)
                        .frame(width: 74)
                        .padding(.vertical, 10)
                        .background(Color.poolInk.opacity(0.05))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                    Button {
                        focusedField = nil
                        if let error = model.addManualDevice(host: manualHost, port: manualPort) {
                            manualError = error
                        } else {
                            manualError = nil
                            manualHost = ""
                            manualPort = ""
                        }
                    } label: {
                        Text("添加")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(Color.poolAccent)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }

                if let manualError {
                    Text(manualError)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.poolRed)
                }

                if !model.isBrowsing {
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            openURL(url)
                        }
                    } label: {
                        Text("本地网络没开？去系统设置里允许")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Color.poolAccent)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    /// 本机在局域网里报的名字。多台手机同名时，Mac 上还是靠它区分收件目录。
    private var localCard: some View {
        PoolCard {
            HStack(spacing: 11) {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color.poolAccent.opacity(0.12))
                    .frame(width: 42, height: 42)
                    .overlay(
                        Image(systemName: "iphone")
                            .font(.system(size: 17))
                            .foregroundStyle(Color.poolAccent)
                    )

                VStack(alignment: .leading, spacing: 3) {
                    Text("本机 · \(model.localDeviceName)")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.poolInk)
                    Text("Mac 上按这个名字建收件目录 Accept/\(model.localDeviceName)/")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.poolInk3)
                        .lineLimit(2)
                }
                Spacer()

                Button {
                    nameDraft = model.localDeviceName
                    showRename = true
                } label: {
                    Text("修改")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Color.poolAccent)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func peerCard(_ peer: PoolPeer) -> some View {
        PoolCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 11) {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(Color.poolAccent.opacity(0.12))
                        .frame(width: 42, height: 42)
                        .overlay(
                            Image(systemName: "laptopcomputer")
                                .font(.system(size: 17))
                                .foregroundStyle(Color.poolAccent)
                        )

                    VStack(alignment: .leading, spacing: 3) {
                        Text(model.shortName(peer.name))
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Color.poolInk)
                        HStack(spacing: 5) {
                            Circle()
                                .fill(peer.isOnline ? Color.poolGreen : Color.poolInk3)
                                .frame(width: 6, height: 6)
                            Text(peer.isOnline ? "在线 · 同一局域网" : "离线")
                                .font(.system(size: 12))
                                .foregroundStyle(Color.poolInk3)
                        }
                    }
                    Spacer()
                }

                HStack(spacing: 14) {
                    Label {
                        Text("指纹 \(peer.fingerprint)")
                    } icon: {
                        Image(systemName: "key.horizontal")
                    }
                    Label {
                        Text("配对于 \(peer.pairedAt.formatted(.dateTime.month().day()))")
                    } icon: {
                        Image(systemName: "link")
                    }
                }
                .font(.system(size: 11.5))
                .foregroundStyle(Color.poolInk3)
                .labelStyle(.titleAndIcon)

                Button {
                    model.unpair(peer)
                } label: {
                    Text("解除配对")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color.poolRed)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(Color.poolRed.opacity(0.08))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var nearbyCard: some View {
        PoolCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 11) {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(Color.poolAccent.opacity(0.12))
                        .frame(width: 42, height: 42)
                        .overlay(
                            Image(systemName: "dot.radiowaves.left.and.right")
                                .font(.system(size: 17))
                                .foregroundStyle(Color.poolAccent)
                        )
                    VStack(alignment: .leading, spacing: 3) {
                        Text(model.nearbyCount > 0 ? "附近有 \(model.nearbyCount) 台设备" : "附近没有发现设备")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Color.poolInk)
                        Text(model.nearbyCount > 0 ? "不认识的不显示名字，要靠配对码才认得" : "有些路由器会挡住广播，收不到就用下面的地址直连")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.poolInk3)
                    }
                    Spacer()
                }

                Button {
                    showPairing = true
                } label: {
                    Text("输入配对码")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(Color.poolAccent)
                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(model.nearbyCount == 0)
                .opacity(model.nearbyCount == 0 ? 0.45 : 1)

                Button {
                    model.scanNearby()
                } label: {
                    HStack(spacing: 6) {
                        if model.isScanning {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "antenna.radiowaves.left.and.right")
                                .font(.system(size: 11))
                        }
                        Text(model.isScanning ? "正在扫这个网段…" : "扫描局域网")
                            .font(.system(size: 12.5, weight: .medium))
                    }
                    .foregroundStyle(Color.poolAccent)
                }
                .buttonStyle(.plain)
                .disabled(model.isScanning)

                if let note = model.lastScanNote, !model.isScanning {
                    Text(note)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.poolInk3)
                }
            }
        }
    }
}

// MARK: - 配对面板

struct PoolPairingSheet: View {
    @EnvironmentObject private var model: PoolAppModel
    @Environment(\.dismiss) private var dismiss

    @State private var pin = ""
    @State private var tries = 5
    @State private var errorText: String?
    @State private var finished = false
    @State private var isChecking = false

    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack {
            Color.poolBg.ignoresSafeArea()

            if finished {
                successView
            } else if tries <= 0 {
                deadView
            } else {
                keypadView
            }
        }
        .onReceive(timer) { _ in
            guard !finished, tries > 0 else { return }
        }
    }

    private var keypadView: some View {
        VStack(spacing: 0) {
            HStack {
                Button("取消") { dismiss() }
                    .font(.system(size: 15))
                    .foregroundStyle(Color.poolInk2)
                Spacer()
                Text("当天有效")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.poolInk3)
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)

            Spacer(minLength: 12)

            VStack(spacing: 0) {
            VStack(spacing: 10) {
                Text("输入配对码")
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(Color.poolInk)
                Text("在对方 App 的设备页上会显示 6 位码，输对就绑定成长期设备。")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.poolInk3)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 40)
            }
            .padding(.top, 18)

            HStack(spacing: 10) {
                ForEach(0..<6, id: \.self) { index in
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.poolCard)
                        .frame(height: 52)
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(errorText == nil ? Color.poolLine : Color.poolRed, lineWidth: 1)
                        )
                        .overlay(
                            Text(digit(at: index))
                                .font(.system(size: 22, weight: .medium).monospacedDigit())
                                .foregroundStyle(Color.poolInk)
                        )
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 24)

            HStack(spacing: 6) {
                if isChecking {
                    ProgressView().controlSize(.mini)
                }
                Text(isChecking ? "正在找设备并核对…" : (errorText ?? "还剩 \(tries) 次机会"))
            }
                .font(.system(size: 12))
                .foregroundStyle(errorText == nil ? Color.poolInk3 : Color.poolRed)
                .padding(.top, 12)

            keypad
                .padding(.top, 26)
            }

            Spacer(minLength: 12)
        }
    }

    private func digit(at index: Int) -> String {
        let chars = Array(pin)
        return index < chars.count ? String(chars[index]) : ""
    }

    private var keypad: some View {
        VStack(spacing: 10) {
            ForEach(0..<4, id: \.self) { row in
                HStack(spacing: 10) {
                    ForEach(0..<3, id: \.self) { col in
                        key(at: row * 3 + col)
                    }
                }
            }
        }
        .padding(.horizontal, 24)
    }

    @ViewBuilder
    private func key(at index: Int) -> some View {
        if index == 9 {
            Color.clear.frame(height: 56)
        } else if index == 11 {
            Button {
                if !pin.isEmpty { pin.removeLast() }
            } label: {
                Image(systemName: "delete.left")
                    .font(.system(size: 18))
                    .foregroundStyle(Color.poolInk2)
                    .frame(maxWidth: .infinity)
                    .frame(height: 56)
            }
            .buttonStyle(.plain)
        } else {
            let label = index == 10 ? "0" : "\(index + 1)"
            Button {
                append(label)
            } label: {
                Text(label)
                    .font(.system(size: 22, weight: .regular).monospacedDigit())
                    .foregroundStyle(Color.poolInk)
                    .frame(maxWidth: .infinity)
                    .frame(height: 56)
                    .background(Color.poolCard)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }

    private func append(_ value: String) {
        guard pin.count < 6 else { return }
        errorText = nil
        pin += value
        guard pin.count == 6 else { return }

        isChecking = true
        Task {
            let ok = await model.completePairing(pin: pin)
            isChecking = false
            if ok {
                finished = true
            } else {
                // 真实原因要露出来：连不上和码不对不是一回事，别都写成“码不对”。
                let reason = model.toast ?? "配对没成，再试一次"
                errorText = reason
                if reason.contains("配对码") {
                    tries -= 1
                    if tries <= 0 { errorText = "次数用完了" }
                }
                pin = ""
            }
        }
    }

    private var successView: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 52))
                .foregroundStyle(Color.poolGreen)
            Text("配对完成")
                .font(.system(size: 21, weight: .semibold))
                .foregroundStyle(Color.poolInk)
            Text("这台设备已进设备列表，之后往池子里放东西就会发过去。")
                .font(.system(size: 12.5))
                .foregroundStyle(Color.poolInk3)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 42)
            Spacer()
            Button {
                dismiss()
            } label: {
                Text("完成")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(Color.poolAccent)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 20)
            .padding(.bottom, 28)
        }
    }

    private var deadView: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "lock.slash")
                .font(.system(size: 46))
                .foregroundStyle(Color.poolRed)
            Text("次数用完了")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(Color.poolInk)
            Text("五次要都输错了。让对方在设备页点「换一个」，再回来输新的。")
                .font(.system(size: 12.5))
                .foregroundStyle(Color.poolInk3)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 46)
            Spacer()
            Button {
                dismiss()
            } label: {
                Text("知道了")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.poolInk)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(Color.poolCard)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 20)
            .padding(.bottom, 28)
        }
    }
}
