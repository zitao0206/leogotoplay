import SwiftUI
import LeoUI
import LeoCore

extension Color {
    // Leo 家族主色调：暖橙红，与 App 图标及 LeoMemo 品牌色一致
    static let leoAccent = Color(red: 0.95, green: 0.405, blue: 0.289)
}

struct Preferences: View {
    @Environment(\.colorScheme) var scheme
    @AppStorage("theme") var theme = 0
    @AppStorage("mock") var mock = false
    @AppStorage("auto") var auto = 0
    @AppStorage("python") var python = localPython
    @AppStorage("cold") var cold = 30.0
    @AppStorage("hot") var hot = 70.0
    @AppStorage("local") var local = true
    @AppStorage("localURL") var localURL = "http://localhost:11434/v1"
    @AppStorage("apiURL") var apiURL = "https://api.openai.com/v1"
    @AppStorage("model") var model = ""
    @State var key = ""
    @State var result = ""
    let vault = KeychainStore(service:"com.leogotoplay.LeoSignal")
    var surface: Color { scheme == .dark ? MacPalette.surface : .white }
    private var databaseSize: String {
        let bytes = ["", "-wal", "-shm"].reduce(Int64(0)) { sum, suffix in
            let attr = try? FileManager.default.attributesOfItem(atPath: MarketStore.url.path + suffix)
            return sum + ((attr?[.size] as? NSNumber)?.int64Value ?? 0)
        }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    var body: some View {
        MacSettingsPage(canvas: scheme == .dark ? MacPalette.canvas : Color(nsColor: .windowBackgroundColor)) {
            MacSettingsCard("全局设置", surface: surface) {
                MacSettingRow("外观") {
                    Picker("外观", selection: $theme) {
                        Text("跟随系统").tag(0)
                        Text("浅色").tag(1)
                        Text("深色").tag(2)
                    }.labelsHidden().fixedSize()
                }
            }
            MacSettingsCard("情绪指标设置", surface: surface) {
                threshold("冰点线", $cold, 1...49)
                Divider()
                threshold("热点线", $hot, 51...99)
            }
            collection
            MacSettingsCard("本地数据库", surface: surface) {
                MacSettingRow("存储位置") {
                    Text(MarketStore.url.path).lineLimit(1).truncationMode(.middle)
                        .textSelection(.enabled).help(MarketStore.url.path)
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Button("在 Finder 中显示") {
                        NSWorkspace.shared.activateFileViewerSelecting([MarketStore.url])
                    }.buttonStyle(.plain).foregroundStyle(Color.leoAccent)
                }
                Divider()
                MacSettingRow("磁盘占用") {
                    Text(databaseSize).font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.secondary).help("含日志及共享内存")
                }
            }
            modelSettings
        }
        .task(id: apiURL) { key = String(decoding: vault.load(account: apiURL) ?? Data(), as: UTF8.self) }
    }

    private func threshold(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        MacSettingRow(title) {
            Text(String(Int(value.wrappedValue))).monospacedDigit().foregroundStyle(.secondary)
            Stepper(title, value: value, in: range).labelsHidden()
        }
    }

    private var collection: some View {
        MacSettingsCard("数据采集设置", surface: surface) {
            MacSettingRow("行情来源") {
                Picker("行情来源", selection: $mock) {
                    Text("AKShare").tag(false)
                    Text("模拟 · 不写入数据库").tag(true)
                }.labelsHidden().fixedSize()
            }
            Divider()
            field("Python 路径", $python)
            Divider()
            MacSettingRow("自动同步") {
                Picker("自动同步", selection: $auto) {
                    Text("仅手动").tag(0)
                    ForEach([1,5,10,30], id: \.self) { Text("交易时段每 \($0) 分钟") }
                }.labelsHidden().fixedSize()
            }
            Text("仅在窗口打开时采集。频繁刷新可能触发新浪限流。同步后检查当日分时缺口，也可手动补采五分钟行情。")
                .font(.callout).foregroundStyle(.secondary).padding(.bottom, 6)
        }
    }

    private func field(_ title: String, _ value: Binding<String>) -> some View {
        MacSettingRow(title) {
            TextField(title, text: value).labelsHidden().multilineTextAlignment(.trailing)
                .textFieldStyle(.plain).frame(maxWidth: 440).help(value.wrappedValue)
        }
    }

    private var modelSettings: some View {
        MacSettingsCard("模型设置 · OpenAI 兼容接口", surface: surface) {
            MacSettingRow("本地服务") {
                Toggle("本地服务", isOn: $local).labelsHidden().toggleStyle(.switch)
            }
            Divider()
            field("服务地址", local ? $localURL : $apiURL)
            Divider()
            field("模型名称", $model)
            if !local {
                Divider()
                MacSettingRow("API Key") {
                    SecureField("API Key", text: $key).labelsHidden().textFieldStyle(.plain)
                        .multilineTextAlignment(.trailing).frame(maxWidth: 320)
                    Button("保存到钥匙串") { vault.save(Data(key.utf8), account: apiURL) }
                        .buttonStyle(.plain).foregroundStyle(Color.leoAccent)
                }
            }
            Divider()
            MacSettingRow("连接测试") {
                Text(result).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                Button("发送测试消息") {
                    result = "正在连接…"
                    Task {
                        do {
                            let client = try local ? LocalChatService(localURL).client(model:model) : ChatAgent(baseURL:apiURL,model:model,key:key)
                            result = try await client.reply(instruction:"仅回复 OK",input:"测试")
                        } catch { result = error.localizedDescription }
                    }
                }.buttonStyle(.plain).foregroundStyle(Color.leoAccent)
            }
        }
    }
}
