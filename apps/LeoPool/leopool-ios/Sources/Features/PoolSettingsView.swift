import SwiftUI
import LeogotoPoolKit

struct PoolSettingsView: View {
    @EnvironmentObject private var model: PoolAppModel

    var body: some View {
        NavigationStack {
            ZStack {
                Color.poolBg.ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        directorySection
                        connectionSection
                        deliverySection
                        aboutSection
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .padding(.bottom, 128)
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.large)
            .toolbarBackground(Color.poolBg, for: .navigationBar)
        }
    }

    // MARK: 共享目录

    private var directorySection: some View {
        VStack(alignment: .leading, spacing: 7) {
            PoolSectionTitle(text: "共享目录")

            PoolCard {
                VStack(spacing: 0) {
                    pathRow(
                        title: "发出去的",
                        path: relativePath(for: .share),
                        hint: "往这里放东西，会自动发给已配对设备"
                    )
                    divider
                    pathRow(
                        title: "收回来的",
                        path: relativePath(for: .accept),
                        hint: "从别的设备拉回来的内容落在这里"
                    )
                    divider
                    valueRow(title: "在「文件」App 中显示", value: "已开启")
                    hint("可在「文件 → 我的 iPhone → LeoPool」直接放入或取出，不需要开 App")
                }
            }

            Text("Share 与 Accept 必须是两个不同目录，不能相互包含——App 启动时会校验，冲突就不落盘。")
                .font(.system(size: 11.5))
                .foregroundStyle(Color.poolInk3)
                .padding(.horizontal, 4)
                .padding(.top, 2)
        }
    }

    private func relativePath(for kind: PoolRootKind) -> String {
        "Documents/LeoPool/\(kind.folderName)"
    }

    // MARK: 发现与连接

    private var connectionSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            PoolSectionTitle(text: "发现与连接")

            PoolCard {
                VStack(spacing: 0) {
                    toggleRow(
                        title: "允许被发现",
                        isOn: Binding(
                            get: { model.allowDiscovery },
                            set: { model.allowDiscovery = $0 }
                        ),
                        editable: true,
                        caption: "附近设备只能看到「有这台设备」，看不到名字和内容"
                    )
                    divider
                    toggleRow(
                        title: "连接需要配对码",
                        isOn: Binding(
                            get: { model.requirePairing },
                            set: { model.requirePairing = $0 }
                        ),
                        editable: true,
                        caption: "关掉后同局域网任何人都能直接连，不建议"
                    )
                    divider
                    valueRow(title: "配对码有效期", value: "1 天")
                }
            }
        }
    }

    // MARK: 投递

    private var deliverySection: some View {
        VStack(alignment: .leading, spacing: 7) {
            PoolSectionTitle(text: "投递")

            PoolCard {
                VStack(spacing: 0) {
                    valueRow(title: "本版模式", value: "只往外出")
                    divider
                    HStack {
                        Text("发送后保留")
                            .font(.system(size: 14))
                            .foregroundStyle(Color.poolInk)
                        Spacer()
                        Picker("发送后保留", selection: $model.shareRetention) {
                            ForEach(PoolShareRetention.allCases, id: \.self) { policy in
                                Text(policy.title).tag(policy)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .tint(Color.poolAccent)
                    }
                    .padding(.vertical, 4)
                    hint(model.shareRetention.detail)
                    divider
                    valueRow(title: "网络范围", value: "同一局域网")
                    hint("跨网段、外网投递不在这一版")
                }
            }

            Text("iPhone 不会后台常驻：退到后台广播就停，对端会显示离线。")
                .font(.system(size: 11.5))
                .foregroundStyle(Color.poolInk3)
                .padding(.horizontal, 4)
        }
    }

    // MARK: 关于

    private var aboutSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            PoolSectionTitle(text: "关于")

            PoolCard {
                VStack(spacing: 0) {
                    valueRow(title: "版本", value: versionText)
                    divider
                    valueRow(title: "配对设备", value: "\(model.devices.count) 台")
                }
            }
        }
    }

    private var versionText: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }

    // MARK: 行

    private var divider: some View {
        Rectangle()
            .fill(Color.poolLine)
            .frame(height: 0.5)
            .padding(.leading, 2)
    }

    private func pathRow(title: String, path: String, hint: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.system(size: 14))
                    .foregroundStyle(Color.poolInk)
                Spacer()
            }
            Text(path)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(Color.poolAccent)
            Text(hint)
                .font(.system(size: 11))
                .foregroundStyle(Color.poolInk3)
        }
        .padding(.vertical, 10)
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(Color.poolInk3)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.bottom, 8)
    }

    private func valueRow(title: String, value: String) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 14))
                .foregroundStyle(Color.poolInk)
            Spacer()
            Text(value)
                .font(.system(size: 13))
                .foregroundStyle(Color.poolInk3)
        }
        .padding(.vertical, 11)
    }

    private func toggleRow(
        title: String,
        isOn: Binding<Bool>,
        editable: Bool,
        caption: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Toggle(isOn: isOn) {
                Text(title)
                    .font(.system(size: 14))
                    .foregroundStyle(Color.poolInk)
            }
            .tint(Color.poolAccent)
            .disabled(!editable)

            Text(caption)
                .font(.system(size: 11))
                .foregroundStyle(Color.poolInk3)
        }
        .padding(.vertical, 9)
    }
}
