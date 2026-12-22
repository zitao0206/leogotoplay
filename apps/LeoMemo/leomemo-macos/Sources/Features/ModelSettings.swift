import SwiftUI
import LeogotoMemoKit
import LeoAgent

private extension ModelProfile.Provider {
    var title: String {
        switch self {
        case .openAI: return T("OpenAI 兼容")
        case .deepSeek: return "DeepSeek"
        case .custom: return T("自定义")
        }
    }
}

struct ModelSettings: View {
    @EnvironmentObject private var store: MemoStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ModelProfile()
    @State private var key = ""
    @State private var checking = false
    @State private var status = ""
    @State private var remove = false
    @State private var testTask: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            SheetHeader(T("自备云端 Key"))
            Grid(alignment: .leading, horizontalSpacing: 15, verticalSpacing: 16) {
                GridRow {
                    Text(T("服务商"))
                    Picker("", selection: Binding(get: { draft.provider }, set: {
                        draft = ModelProfile(provider: $0)
                        key = ""
                    })) {
                        ForEach(ModelProfile.Provider.allCases, id: \.self) { Text($0.title).tag($0) }
                    }.labelsHidden()
                }
                GridRow { Text("Base URL"); TextField("https://api.example.com/v1", text: $draft.baseURL) }
                GridRow { Text(T("模型名称")); TextField("gpt-4o-mini", text: $draft.model) }
                GridRow {
                    Text("API Key")
                    SecureField(store.profile?.baseURL == draft.baseURL ? T("已保存，留空保留") : T("Key 仅存本机"), text: $key)
                }
            }.textFieldStyle(.roundedBorder).disabled(checking)
            Text(T("Key 存在本机钥匙串。请求仅通过 HTTPS 发送。未配置时可正常复习。测试会发送一条简短请求。"))
                .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
            if !status.isEmpty { Text(status).foregroundStyle(MemoTheme.accent) }
            HStack {
                if store.profile != nil {
                    Button(T("移除配置"), role: .destructive) { remove = true }
                }
                Spacer()
                if checking { ProgressView().controlSize(.small) }
                Button(T("测试连接")) { run(test: true) }
                Button(T("保存")) { run(test: false) }.primaryAction().keyboardShortcut(.defaultAction)
            }.disabled(checking)
        }
        .padding(24).frame(width: 530)
        .dismissOnOutsideClick()
        .onAppear { draft = store.profile ?? ModelProfile() }
        .onDisappear { testTask?.cancel() }
        .onChange(of: draft) { _ in status = "" }
        .onChange(of: key) { _ in status = "" }
        .onChange(of: draft.baseURL) { _ in key = "" }
        .alert(T("移除配置"), isPresented: $remove) {
            Button(T("删除"), role: .destructive) {
                store.disconnect()
                if store.profile == nil { dismiss() } else { status = T("钥匙串操作失败") }
            }
            Button(T("取消"), role: .cancel) {}
        }
        .dialogAllowsAppTermination()
    }

    private func run(test: Bool) {
        let secret = key.isEmpty ? (store.storedKey(for: draft) ?? "") : key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let client = try? draft.client(key: secret) else {
            status = T("请检查 HTTPS 地址、模型名称和 Key")
            return
        }
        if !test {
            if store.save(draft, key: secret) { dismiss() } else { status = T("钥匙串操作失败") }
            return
        }
        checking = true
        status = ""
        testTask = Task {
            defer { checking = false }
            do {
                _ = try await client.reply(instruction: "Reply OK only.", input: "Test")
                status = T("连接成功")
            } catch AgentError.http(let code) {
                status = T("连接失败") + " (HTTP \(code))"
            } catch { status = T("连接失败") }
        }
    }
}
