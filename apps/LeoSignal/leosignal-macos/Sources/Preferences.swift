import SwiftUI
import LeoUI
import LeoCore

extension Color {
    // Leo 家族主色调：暖橙红，与 App 图标及 LeoMemo 品牌色一致
    static let leoAccent = Color(red: 0.95, green: 0.405, blue: 0.289)
}

struct Preferences: View {
    @Environment(\.dismiss) var dismiss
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
    var body: some View {
        VStack {
            HStack {
                Text("设置").font(.title2.bold())
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
            }.padding()
            MacSettingsPage(canvas:scheme == .dark ? MacPalette.canvas : Color(nsColor:.windowBackgroundColor)) {
                MacSettingsCard("通用",surface:surface) {
                    Picker("外观",selection:$theme) {
                        Text("跟随系统").tag(0); Text("浅色").tag(1); Text("深色").tag(2)
                    }
                    Stepper("冰点线  \(Int(cold))",value:$cold,in:1...49)
                    Stepper("热点线  \(Int(hot))",value:$hot,in:51...99)
                }
                MacSettingsCard("数据采集",surface:surface) {
                    Picker("行情来源",selection:$mock) {
                        Text("AKShare").tag(false); Text("模拟 · 不写入数据库").tag(true)
                    }
                    TextField("Python",text:$python)
                    Picker("自动同步",selection:$auto) {
                        Text("仅手动").tag(0)
                        ForEach([1,5,10,30],id:\.self) { Text("交易时段每 \($0) 分钟") }
                    }
                    Text("新浪行情逐页拉取，频繁刷新可能限流。仅窗口打开时采集。未采集的分钟不会自动补齐。").foregroundStyle(.secondary)
                }
                MacSettingsCard("本地数据库",surface:surface) {
                    Text(MarketStore.url.path).textSelection(.enabled)
                    let bytes = ["","-wal","-shm"].reduce(Int64(0)) { sum, suffix in
                        let attr = try? FileManager.default.attributesOfItem(atPath:MarketStore.url.path+suffix)
                        return sum + ((attr?[.size] as? NSNumber)?.int64Value ?? 0)
                    }
                    LabeledContent("含日志及共享内存",value:ByteCountFormatter.string(fromByteCount:bytes,countStyle:.file))
                    Button("在 Finder 中显示") { NSWorkspace.shared.activateFileViewerSelecting([MarketStore.url]) }
                }
                MacSettingsCard("模型 · OpenAI 兼容接口",surface:surface) {
                    Toggle("本地服务",isOn:$local)
                    TextField("地址",text:local ? $localURL : $apiURL)
                    TextField("模型名称",text:$model)
                    if !local {
                        SecureField("API Key",text:$key)
                        Button("保存到钥匙串") { vault.save(Data(key.utf8),account:apiURL) }
                    }
                    Button("发送测试消息") {
                        result = "正在连接…"
                        Task {
                            do {
                                let client = try local ? LocalChatService(localURL).client(model:model) : ChatAgent(baseURL:apiURL,model:model,key:key)
                                result = try await client.reply(instruction:"仅回复 OK",input:"测试")
                            } catch { result = error.localizedDescription }
                        }
                    }
                    Text(result)
                }
            }
        }.frame(width:570,height:610)
        .task(id:apiURL) { key = String(decoding:vault.load(account:apiURL) ?? Data(),as:UTF8.self) }
    }
}
